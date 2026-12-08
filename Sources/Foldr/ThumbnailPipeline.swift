import AppKit
import ImageIO
import QuickLookThumbnailing
import UniformTypeIdentifiers
import FoldrCore

final class PhotoThumbnail {
    let image: NSImage
    let detail: String
    let cost: Int
    init(_ image: CGImage, width: Int, height: Int, embedded: Bool = false) {
        self.image = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
        detail = width > 0 ? "\(width) × \(height)\(embedded ? " · embedded preview" : " pixels")" : ""
        cost = image.bytesPerRow * image.height
    }
}

/// All scheduling and cache access happens on the main queue. Decoding is bounded
/// to three workers, and consumers cancel when their reusable tile leaves view.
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
        var quickLook: QLThumbnailGenerator.Request?
    }
    private let cache = NSCache<NSString, PhotoThumbnail>()
    private let workers = OperationQueue()
    private var jobs: [String: Job] = [:]
    private(set) var decodeCount = 0
    var pendingCount: Int { jobs.count }
    private init() {
        cache.totalCostLimit = 64 * 1024 * 1024
        cache.countLimit = 350
        workers.maxConcurrentOperationCount = 3; workers.qualityOfService = .userInitiated
    }
    func request(_ entry: FileEntry, pixels: Int, completion: @escaping (PhotoThumbnail?) -> Void) -> Ticket {
        let key = "\(entry.url.path)|\(entry.size)|\(entry.modified?.timeIntervalSince1970 ?? 0)|\(pixels)"
        if let cached = cache.object(forKey: key as NSString) { completion(cached); return Ticket {} }
        let id = UUID()
        let ticket = Ticket { [weak self] in
            guard let self, let job = self.jobs[key] else { return }
            job.listeners.removeValue(forKey: id)
            if job.listeners.isEmpty {
                job.operation?.cancel()
                if let request = job.quickLook { QLThumbnailGenerator.shared.cancel(request) }
                self.jobs.removeValue(forKey: key)
            }
        }
        if let job = jobs[key] { job.listeners[id] = completion; return ticket }
        let job = Job(); job.listeners[id] = completion; jobs[key] = job
        let operation = BlockOperation()
        operation.addExecutionBlock { [weak self, weak job, weak operation] in
            guard let operation, !operation.isCancelled else { return }
            let decoded = autoreleasepool { Self.decode(entry.url, pixels: pixels) }
            guard !operation.isCancelled else { return }
            DispatchQueue.main.async {
                guard let self, let job, self.jobs[key] === job else { return }
                self.decodeCount += 1
                if let decoded { self.finish(decoded, key: key, job: job); return }
                let request = QLThumbnailGenerator.Request(fileAt: entry.url, size: CGSize(width: pixels, height: pixels), scale: 1, representationTypes: .thumbnail)
                if entry.url.pathExtension.lowercased() == "hif" { request.contentType = .heic }
                job.quickLook = request
                QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { [weak self, weak job] representation, _ in
                    DispatchQueue.main.async {
                        guard let self, let job, self.jobs[key] === job else { return }
                        let result = representation.map { PhotoThumbnail($0.cgImage, width: 0, height: 0) }
                        self.finish(result, key: key, job: job)
                    }
                }
            }
        }
        job.operation = operation; workers.addOperation(operation)
        return ticket
    }
    private func finish(_ thumbnail: PhotoThumbnail?, key: String, job: Job) {
        if let thumbnail { cache.setObject(thumbnail, forKey: key as NSString, cost: thumbnail.cost) }
        jobs.removeValue(forKey: key)
        for callback in job.listeners.values { callback(thumbnail) }
    }
    private static func decode(_ url: URL, pixels: Int) -> PhotoThumbnail? {
        var options: [CFString: Any] = [kCGImageSourceShouldCache: false]
        let ext = url.pathExtension.lowercased()
        if ext == "hif" { options[kCGImageSourceTypeIdentifierHint] = UTType.heic.identifier }
        var embedded = false
        let source: CGImageSource?
        if ext == "raf", let data = try? RAFPreview.embeddedJPEG(at: url) {
            source = CGImageSourceCreateWithData(data as CFData, options as CFDictionary); embedded = true
        } else { source = CGImageSourceCreateWithURL(url as CFURL, options as CFDictionary) }
        guard let source, let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: pixels,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true
        ] as CFDictionary) else { return nil }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        return PhotoThumbnail(image, width: properties?[kCGImagePropertyPixelWidth] as? Int ?? 0,
                              height: properties?[kCGImagePropertyPixelHeight] as? Int ?? 0, embedded: embedded)
    }
}
