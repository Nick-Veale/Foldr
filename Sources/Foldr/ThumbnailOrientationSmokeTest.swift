import AppKit
import ImageIO
import UniformTypeIdentifiers
import FoldrCore

/// Asymmetric colour corners catch rotation, mirroring, clipping and black bands.
/// All fixtures are generated; no personal photos are copied into the test suite.
@MainActor
func runThumbnailOrientationSmokeTest(in root: URL) async throws {
    let colours: [[UInt8]] = [[240, 20, 20, 255], [20, 220, 40, 255], [20, 40, 240, 255], [240, 220, 20, 255]]
    let width = 960, height = 640
    var bytes = [UInt8]()
    for y in 0..<height {
        for x in 0..<width { bytes += colours[(y < height / 2 ? 0 : 2) + (x < width / 2 ? 0 : 1)] }
    }
    let source = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                         space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                         provider: CGDataProvider(data: Data(bytes) as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    let expected = [[0, 1, 2, 3], [1, 0, 3, 2], [3, 2, 1, 0], [2, 3, 0, 1],
                    [0, 2, 1, 3], [2, 0, 3, 1], [3, 1, 2, 0], [1, 3, 0, 2]]
    let cache = root.appendingPathComponent("orientation-cache", isDirectory: true)
    let pipeline = ThumbnailPipeline(cacheDirectory: cache)
    var entries: [(FileEntry, Int, Int)] = []
    func request(_ pipeline: ThumbnailPipeline, entry: FileEntry, pixels: Int) async throws -> PhotoThumbnail {
        var result: PhotoThumbnail?, completed = false
        let ticket = pipeline.request(entry, pixels: pixels) { result = $0; completed = true }
        defer { ticket.cancel() }
        let deadline = Date().addingTimeInterval(8)
        while !completed && Date() < deadline { try await Task.sleep(nanoseconds: 10_000_000) }
        guard let result else { throw SmokeFailure.failed("Missing oriented preview: \(entry.name)") }
        return result
    }
    func check(_ thumbnail: PhotoThumbnail, orientation: Int, name: String) throws {
        let image = thumbnail.bitmap
        guard (orientation <= 4 ? image.width > image.height : image.height > image.width),
              let raw = image.dataProvider?.data else { throw SmokeFailure.failed("Wrong oriented dimensions: \(name)") }
        let pixels = CFDataGetBytePtr(raw)!
        let points = [(1, 1), (7, 1), (1, 7), (7, 7)]
        for (index, point) in points.enumerated() {
            let offset = (image.height * point.1 / 8) * image.bytesPerRow + (image.width * point.0 / 8) * 4
            let colour = colours[expected[orientation - 1][index]]
            guard (0..<4).allSatisfy({ abs(Int(pixels[offset + $0]) - Int(colour[$0])) < 40 }) else {
                throw SmokeFailure.failed("Wrong preview corner \(index), orientation \(orientation): \(name)")
            }
        }
    }
    for (type, ext) in [(UTType.jpeg, "jpg"), (UTType.heic, "HIF")] {
        for orientation in 1...8 {
            let url = root.appendingPathComponent("orientation-\(orientation).\(ext)")
            guard let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else { throw SmokeFailure.failed("Orientation fixture encoder missing") }
            CGImageDestinationAddImage(destination, source, [kCGImagePropertyOrientation: orientation,
                                                           kCGImageDestinationEmbedThumbnail: true,
                                                           kCGImageDestinationLossyCompressionQuality: 1] as CFDictionary)
            guard CGImageDestinationFinalize(destination) else { throw SmokeFailure.failed("Orientation fixture encoding failed") }
            let entry = try FileEntry(url: url)
            if ext == "HIF" && orientation == 8 {
                // Simulate a bad preview left by 0.5.6; a rendering revision must
                // regenerate it without asking the user to clear their cache.
                let legacy = ThumbnailDiskCache(directory: cache)
                let key = "v2|\(entry.url.path)|\(entry.size)|\(entry.modified?.timeIntervalSince1970 ?? 0)|320"
                legacy.store(PhotoThumbnail(source, width: width, height: height), key: key)
                await Task.detached { legacy.flush() }.value
            }
            for size in [320, 768] {
                let thumbnail = try await request(pipeline, entry: entry, pixels: size)
                try check(thumbnail, orientation: orientation, name: "\(entry.name) / \(size)")
                entries.append((entry, orientation, size))
            }
        }
    }
    await Task.detached { pipeline.flushDiskCache() }.value
    let reopened = ThumbnailPipeline(cacheDirectory: cache)
    for (entry, orientation, size) in entries {
        let thumbnail = try await request(reopened, entry: entry, pixels: size)
        try check(thumbnail, orientation: orientation, name: "cached \(entry.name) / \(size)")
    }
    guard reopened.decodeCount == 0, reopened.diskHitCount == entries.count else { throw SmokeFailure.failed("Oriented previews were not restored from disk") }
    print("Orientation checks passed: all 8 JPEG/HIF orientations, tiles, inspector, disk cache")
}

/// Optional read-only check for camera-specific HEIF containers that synthetic
/// ImageIO encoders don't reproduce. Logs only pixel differences, never images.
@MainActor
func runCameraOrientationSmokeTest(_ url: URL) async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("FoldrCameraOrientation-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let pipeline = ThumbnailPipeline(cacheDirectory: root)
    let entry = try await Task.detached { try FileEntry(url: url) }.value
    let reference = await Task.detached { () -> CGImage? in
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false,
                                                                   kCGImageSourceTypeIdentifierHint: UTType.heic.identifier] as CFDictionary),
              let image = CGImageSourceCreateThumbnailAtIndex(source, CGImageSourceGetPrimaryImageIndex(source), [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 320,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary) else { return nil }
        return ThumbnailPipeline.rasterize(image)
    }.value
    guard let reference else { throw SmokeFailure.failed("Camera orientation reference unavailable") }
    func signature(_ image: CGImage) -> [UInt8] {
        let context = CGContext(data: nil, width: 32, height: 32, bitsPerComponent: 8, bytesPerRow: 128,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: 32, height: 32))
        return Array(UnsafeBufferPointer(start: context.data!.assumingMemoryBound(to: UInt8.self), count: 4096))
    }
    func compare(_ pipeline: ThumbnailPipeline) async throws {
        var thumbnail: PhotoThumbnail?, completed = false
        let ticket = pipeline.request(entry, pixels: 320) { thumbnail = $0; completed = true }
        defer { ticket.cancel() }
        let deadline = Date().addingTimeInterval(30)
        while !completed && Date() < deadline { try await Task.sleep(nanoseconds: 10_000_000) }
        guard let thumbnail else { throw SmokeFailure.failed("Camera thumbnail unavailable") }
        let a = signature(reference), b = signature(thumbnail.bitmap)
        let error = zip(a, b).reduce(0.0) { $0 + Double(abs(Int($1.0) - Int($1.1))) } / Double(a.count)
        print("Camera orientation difference: \(error)")
        guard error < 1, thumbnail.bitmap.width == reference.width, thumbnail.bitmap.height == reference.height else {
            throw SmokeFailure.failed("Camera thumbnail orientation/clipping differs from generated preview")
        }
    }
    try await compare(pipeline)
    await Task.detached { pipeline.flushDiskCache() }.value
    let reopened = ThumbnailPipeline(cacheDirectory: root)
    try await compare(reopened)
    guard reopened.diskHitCount == 1 else { throw SmokeFailure.failed("Camera preview cache was not checked") }
    print("Camera orientation passed: fresh decode and disk cache")
}
