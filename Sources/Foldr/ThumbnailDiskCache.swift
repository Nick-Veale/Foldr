import Foundation
import CryptoKit
import ImageIO
import UniformTypeIdentifiers

/// Disposable, private, local cache. Source size/mtime are already in the key;
/// cache hits never reopen the original image on the server.
final class ThumbnailDiskCache {
    private struct Record: Codable {
        let width: Int
        let height: Int
        let embedded: Bool
        let image: Data
    }
    let directory: URL
    private let budget: Int
    private let writes = DispatchQueue(label: "app.foldr.thumbnail-cache", qos: .utility)
    init(directory: URL? = nil, budget: Int = 256 * 1024 * 1024) {
        self.directory = directory ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("app.foldr.mac/Thumbnails-v2", isDirectory: true)
        self.budget = budget
    }
    func file(for key: String) -> URL {
        let hash = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent(hash).appendingPathExtension("thumb")
    }
    func load(key: String, pixels: Int) -> PhotoThumbnail? {
        let url = file(for: key)
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 32 * 1024 * 1024,
              let data = try? Data(contentsOf: url), let record = try? PropertyListDecoder().decode(Record.self, from: data),
              let source = CGImageSourceCreateWithData(record.image as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: pixels,
                kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary), let bitmap = ThumbnailPipeline.rasterize(image) else { return nil }
        return PhotoThumbnail(bitmap, width: record.width, height: record.height, embedded: record.embedded)
    }
    func store(_ thumbnail: PhotoThumbnail, key: String) {
        writes.async { [self] in
            autoreleasepool {
                let fm = FileManager.default
                do {
                    try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                    let data = NSMutableData()
                    // PNG preserves transparency and avoids quality loss on cache hits.
                    guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return }
                    CGImageDestinationAddImage(destination, thumbnail.bitmap, nil)
                    guard CGImageDestinationFinalize(destination) else { return }
                    let record = Record(width: thumbnail.originalWidth, height: thumbnail.originalHeight, embedded: thumbnail.embedded, image: data as Data)
                    let encoder = PropertyListEncoder(); encoder.outputFormat = .binary
                    let encoded = try encoder.encode(record)
                    guard encoded.count <= budget else { return }
                    try encoded.write(to: file(for: key), options: .atomic)
                    prune()
                } catch { /* An unavailable/full local cache must never prevent previews. */ }
            }
        }
    }
    private func prune() {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey]) else { return }
        let files = urls.filter { $0.pathExtension == "thumb" }.compactMap { url -> (URL, Int, Date)? in
            guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]) else { return nil }
            return (url, values.fileSize ?? 0, values.contentModificationDate ?? .distantPast)
        }.sorted { $0.2 < $1.2 }
        var size = files.reduce(0) { $0 + $1.1 }
        for (url, bytes, _) in files where size > budget {
            if (try? fm.removeItem(at: url)) != nil { size -= bytes }
        }
    }
    /// For deterministic cache tests; never called by the interface.
    func flush() { writes.sync { prune() } }
}
