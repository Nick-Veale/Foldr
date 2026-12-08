import AppKit
import ImageIO
import QuickLookThumbnailing
import UniformTypeIdentifiers
import FoldrCore

final class PhotoThumbnail {
    let bitmap: CGImage
    let image: NSImage
    let originalWidth: Int
    let originalHeight: Int
    let embedded: Bool
    var detail: String { originalWidth > 0 ? "\(originalWidth) × \(originalHeight)\(embedded ? " · embedded preview" : " pixels")" : "" }
    var cost: Int { bitmap.bytesPerRow * bitmap.height }
    init(_ image: CGImage, width: Int, height: Int, embedded: Bool = false) {
        bitmap = image
        self.image = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
        originalWidth = width; originalHeight = height; self.embedded = embedded
    }
}

/// Main-queue scheduling; all file access, decoding, and Quick Look work stays
/// on bounded workers. Inspector requests have a lane independent of tile scans.
final class ThumbnailPipeline {
    static let shared = ThumbnailPipeline()
    final class Ticket {
        private var cancellation: (() -> Void)?
        init(_ cancellation: @escaping () -> Void) { self.cancellation = cancellation }
        func cancel() { cancellation?(); cancellation = nil }
        deinit { cancellation?() }
    }
    private final class Job {
        var listeners: [UUID: (PhotoThumbnail?) -> Void] = [:]
        var operation: Operation?
    }
    private let cache = NSCache<NSString, PhotoThumbnail>()
    private let tiles = OperationQueue(), inspector = OperationQueue(), cacheReads = OperationQueue()
    private let disk: ThumbnailDiskCache
    private let decoder: (URL, Int, Operation) -> PhotoThumbnail?
    private var jobs: [String: Job] = [:]
    private(set) var decodeCount = 0
    private(set) var diskHitCount = 0
    var pendingCount: Int { jobs.count }
    init(cacheDirectory: URL? = nil, decode: ((URL, Int, Operation) -> PhotoThumbnail?)? = nil) {
        disk = ThumbnailDiskCache(directory: cacheDirectory)
        decoder = decode ?? Self.decode
        cache.totalCostLimit = 64 * 1024 * 1024; cache.countLimit = 350
        tiles.maxConcurrentOperationCount = 2; tiles.qualityOfService = .utility
        inspector.maxConcurrentOperationCount = 1; inspector.qualityOfService = .userInitiated
        cacheReads.maxConcurrentOperationCount = 2; cacheReads.qualityOfService = .userInitiated
    }
    private func key(_ entry: FileEntry, pixels: Int) -> String {
        // Rendering revision: ignore previously cached rotated/clipped HEIF tiles.
        "v3|\(entry.url.path)|\(entry.size)|\(entry.modified?.timeIntervalSince1970 ?? 0)|\(pixels)"
    }
    func cached(_ entry: FileEntry, pixels: Int) -> PhotoThumbnail? {
        cache.object(forKey: key(entry, pixels: pixels) as NSString)
    }
    func request(_ entry: FileEntry, pixels: Int, completion: @escaping (PhotoThumbnail?) -> Void) -> Ticket {
        let key = key(entry, pixels: pixels)
        if let cached = cache.object(forKey: key as NSString) { completion(cached); return Ticket {} }
        let id = UUID()
        let ticket = Ticket { [weak self] in
            guard let self, let job = self.jobs[key] else { return }
            job.listeners.removeValue(forKey: id)
            if job.listeners.isEmpty {
                // Cancellation itself must never wait for a server or Quick Look.
                job.operation?.cancel(); self.jobs.removeValue(forKey: key)
            }
        }
        if let job = jobs[key] { job.listeners[id] = completion; return ticket }
        let job = Job(); job.listeners[id] = completion; jobs[key] = job
        let lookup = BlockOperation(), disk = self.disk
        lookup.queuePriority = pixels > 320 ? .veryHigh : .normal
        lookup.addExecutionBlock { [weak self, weak job, weak lookup] in
            guard let lookup, !lookup.isCancelled else { return }
            let saved = autoreleasepool { disk.load(key: key, pixels: pixels) }
            guard !lookup.isCancelled else { return }
            DispatchQueue.main.async {
                guard let self, let job, self.jobs[key] === job else { return }
                if let saved {
                    self.diskHitCount += 1; self.finish(saved, key: key, job: job)
                } else { self.startDecode(entry, pixels: pixels, key: key, job: job) }
            }
        }
        // Local cache hits must not queue behind an uninterruptible server read.
        job.operation = lookup; cacheReads.addOperation(lookup)
        return ticket
    }
    private func startDecode(_ entry: FileEntry, pixels: Int, key: String, job: Job) {
        let operation = BlockOperation(), disk = self.disk, decoder = self.decoder
        operation.addExecutionBlock { [weak self, weak job, weak operation] in
            guard let operation, !operation.isCancelled else { return }
            autoreleasepool {
                let decoded = decoder(entry.url, pixels, operation)
                guard !operation.isCancelled else { return }
                let result = decoded ?? Self.quickLook(entry.url, pixels: pixels, operation: operation)
                guard !operation.isCancelled else { return }
                if let result { disk.store(result, key: key) }
                DispatchQueue.main.async {
                    guard let self, let job, self.jobs[key] === job else { return }
                    self.decodeCount += 1
                    self.finish(result, key: key, job: job)
                }
            }
        }
        job.operation = operation
        (pixels > 320 ? inspector : tiles).addOperation(operation)
    }
    private func finish(_ thumbnail: PhotoThumbnail?, key: String, job: Job) {
        if let thumbnail { cache.setObject(thumbnail, forKey: key as NSString, cost: thumbnail.cost) }
        jobs.removeValue(forKey: key)
        for callback in job.listeners.values { callback(thumbnail) }
    }
    func flushDiskCache() { disk.flush() }
    private static func decode(_ url: URL, pixels: Int, operation: Operation) -> PhotoThumbnail? {
        var options: [CFString: Any] = [kCGImageSourceShouldCache: false]
        let ext = url.pathExtension.lowercased()
        if ext == "hif" { options[kCGImageSourceTypeIdentifierHint] = UTType.heic.identifier }
        var embedded = false
        let source: CGImageSource?
        if ext == "raf", let data = try? RAFPreview.embeddedJPEG(at: url) {
            source = CGImageSourceCreateWithData(data as CFData, options as CFDictionary); embedded = true
        } else { source = CGImageSourceCreateWithURL(url as CFURL, options as CFDictionary) }
        guard !operation.isCancelled, let source else { return nil }
        let index = CGImageSourceGetPrimaryImageIndex(source)
        var thumbnailOptions: [CFString: Any] = [
            kCGImageSourceThumbnailMaxPixelSize: pixels,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true
        ]
        // ImageIO can rotate the bounds of a Fuji HEIF embedded thumbnail without
        // rotating its pixels, producing a sideways image and a black strip.
        // Generate HEIF tiles from the primary image with the orientation transform;
        // JPEG/RAF embedded previews remain usable. All results stay size-bounded.
        let sourceType = CGImageSourceGetType(source).flatMap { UTType($0 as String) }
        let requiresGeneratedThumbnail = ["hif", "heif", "heic", "avif"].contains(ext)
            || sourceType?.conforms(to: .heif) == true
        var image: CGImage?
        if pixels <= 320 && !requiresGeneratedThumbnail {
            image = CGImageSourceCreateThumbnailAtIndex(source, index, thumbnailOptions as CFDictionary)
        }
        guard !operation.isCancelled else { return nil }
        if image == nil {
            thumbnailOptions[kCGImageSourceCreateThumbnailFromImageAlways] = true
            image = CGImageSourceCreateThumbnailAtIndex(source, index, thumbnailOptions as CFDictionary)
        }
        guard !operation.isCancelled, let image, let bitmap = rasterize(image) else { return nil }
        // Grid captions don't use dimensions; avoid another metadata read there.
        let properties = pixels > 320 ? CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any] : nil
        return PhotoThumbnail(bitmap, width: properties?[kCGImagePropertyPixelWidth] as? Int ?? 0,
                              height: properties?[kCGImagePropertyPixelHeight] as? Int ?? 0, embedded: embedded)
    }
    /// Force all lazy decoding/provider reads to finish here, before AppKit draws.
    static func rasterize(_ image: CGImage) -> CGImage? {
        guard image.width > 0, image.height > 0, image.width <= 2560, image.height <= 2560,
              let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return context.makeImage()
    }
    private final class QuickLookResult {
        private let lock = NSLock()
        private var image: CGImage?
        func set(_ image: CGImage?) { lock.lock(); self.image = image; lock.unlock() }
        func get() -> CGImage? { lock.lock(); defer { lock.unlock() }; return image }
    }
    private static func quickLook(_ url: URL, pixels: Int, operation: Operation) -> PhotoThumbnail? {
        guard !operation.isCancelled else { return nil }
        let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: pixels, height: pixels), scale: 1, representationTypes: .thumbnail)
        if url.pathExtension.lowercased() == "hif" { request.contentType = .heic }
        let result = QuickLookResult(), finished = DispatchSemaphore(value: 0)
        QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { representation, _ in
            result.set(representation?.cgImage); finished.signal()
        }
        // Keep fallback requests inside the same concurrency budget. Previously
        // they escaped the queue and could flood the server with parallel reads.
        let deadline = ProcessInfo.processInfo.systemUptime + 15
        while finished.wait(timeout: .now() + 0.05) == .timedOut {
            if operation.isCancelled || ProcessInfo.processInfo.systemUptime > deadline {
                QLThumbnailGenerator.shared.cancel(request); return nil
            }
        }
        guard !operation.isCancelled, let image = result.get(), let bitmap = rasterize(image) else { return nil }
        return PhotoThumbnail(bitmap, width: 0, height: 0)
    }
}
