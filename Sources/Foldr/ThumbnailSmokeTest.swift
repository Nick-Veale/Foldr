import AppKit
import ImageIO
import UniformTypeIdentifiers
import FoldrCore

private final class PreviewTestState {
    private let lock = NSLock()
    private var count = 0
    private var usedMain = false
    func record() { lock.lock(); count += 1; usedMain = usedMain || Thread.isMainThread; lock.unlock() }
    var calls: Int { lock.lock(); defer { lock.unlock() }; return count }
    var ranOnMain: Bool { lock.lock(); defer { lock.unlock() }; return usedMain }
}

@MainActor
func runThumbnailSmokeTest(browser: BrowserPaneController) async throws {
    func check(_ value: @autoclosure () -> Bool, _ message: String) throws {
        if !value() { throw SmokeFailure.failed(message) }
    }
    func until(_ message: String, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(8)
        while !condition() {
            if Date() > deadline { throw SmokeFailure.failed("Timed out: \(message)") }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
    }
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("FoldrThumbnails-\(UUID().uuidString)")
    try fm.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: root) }
    try await runThumbnailOrientationSmokeTest(in: root)
    let jpeg = root.appendingPathComponent("source.jpg")
    let context = CGContext(data: nil, width: 1600, height: 1000, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.setFillColor(NSColor.systemTeal.cgColor); context.fill(CGRect(x: 0, y: 0, width: 1600, height: 1000))
    let destination = CGImageDestinationCreateWithURL(jpeg as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, context.makeImage()!, nil)
    try check(CGImageDestinationFinalize(destination), "Thumbnail fixture written")
    let entry = try FileEntry(url: jpeg)
    let cacheURL = root.appendingPathComponent("cache-test")
    let pipeline = ThumbnailPipeline(cacheDirectory: cacheURL)
    var first: PhotoThumbnail?, second: PhotoThumbnail?
    let a = pipeline.request(entry, pixels: 320) { first = $0 }
    let b = pipeline.request(entry, pixels: 320) { second = $0 }
    defer { a.cancel(); b.cancel() }
    try await until("deduplicated thumbnails") { first != nil && second != nil }
    try check(pipeline.decodeCount == 1 && first === second, "Duplicate requests share a single decode")
    try check(max(first!.bitmap.width, first!.bitmap.height) <= 320, "Tiles decode at bounded resolution")
    await Task.detached { pipeline.flushDiskCache() }.value
    let fresh = ThumbnailPipeline(cacheDirectory: cacheURL)
    var restored: PhotoThumbnail?
    let c = fresh.request(entry, pixels: 320) { restored = $0 }; defer { c.cancel() }
    try await until("persistent thumbnail") { restored != nil }
    try check(fresh.diskHitCount == 1 && fresh.decodeCount == 0, "A new pipeline reuses local previews without decoding the source")

    let updatedDate = Date().addingTimeInterval(20)
    try fm.setAttributes([.modificationDate: updatedDate], ofItemAtPath: jpeg.path)
    let changed = try FileEntry(url: URL(fileURLWithPath: jpeg.path))
    var updated: PhotoThumbnail?
    let d = fresh.request(changed, pixels: 320) { updated = $0 }; defer { d.cancel() }
    try await until("changed image invalidation") { updated != nil }
    try check(fresh.decodeCount == 1, "An updated source invalidates the disk and memory thumbnail")
    await Task.detached { fresh.flushDiskCache() }.value

    let raf = root.appendingPathComponent("source.RAF"), jpegData = try Data(contentsOf: jpeg)
    var header = Data(repeating: 0, count: 128)
    header.replaceSubrange(0..<16, with: "FUJIFILMCCD-RAW ".utf8)
    for (offset, value) in [(84, 128), (88, jpegData.count)] {
        for i in 0..<4 { header[offset+i] = UInt8(truncatingIfNeeded: value >> (8 * (3-i))) }
    }
    try (header + jpegData).write(to: raf)
    var raw: PhotoThumbnail?
    let rawTicket = fresh.request(try FileEntry(url: raf), pixels: 768) { raw = $0 }; defer { rawTicket.cancel() }
    try await until("embedded RAF inspector preview") { raw != nil }
    try check(raw!.embedded && raw!.originalWidth == 1600 && max(raw!.bitmap.width, raw!.bitmap.height) == 768, "RAW inspector keeps bounded embedded JPEG decoding")
    await Task.detached { fresh.flushDiskCache() }.value

    // Simulate slow server decodes while keeping the main thread available.
    let state = PreviewTestState(), gate = DispatchSemaphore(value: 0), thumbnail = first!
    let slow = ThumbnailPipeline(cacheDirectory: cacheURL) { _, pixels, _ in
        state.record()
        if pixels <= 320 { _ = gate.wait(timeout: .now() + 5) }
        return thumbnail
    }
    var tickets: [ThumbnailPipeline.Ticket] = [], callbacks = 0
    for index in 0..<12 {
        let url = root.appendingPathComponent("slow-\(index).jpg")
        try fm.linkItem(at: jpeg, to: url)
        tickets.append(slow.request(try FileEntry(url: url), pixels: 320) { _ in callbacks += 1 })
    }
    defer { tickets.forEach { $0.cancel() }; gate.signal(); gate.signal() }
    try await until("two busy tile workers") { state.calls == 2 }
    var cacheBypassed = false
    let cachedTicket = slow.request(entry, pixels: 320) { cacheBypassed = $0 != nil }; defer { cachedTicket.cancel() }
    try await until("disk cache bypasses slow network reads") { cacheBypassed }
    try check(slow.diskHitCount == 1 && state.calls == 2, "Cached previews remain available while both image workers are blocked")
    var inspected = false
    let inspector = slow.request(entry, pixels: 768) { inspected = $0 != nil }; defer { inspector.cancel() }
    try await until("inspector bypasses tile queue") { inspected }
    try check(state.calls == 3 && !state.ranOnMain, "Tile concurrency is bounded and inspector gets an independent worker")
    tickets.forEach { $0.cancel() }
    try check(slow.pendingCount == 0, "Navigation cancellation immediately removes queued tile jobs")
    gate.signal(); gate.signal()
    try await Task.sleep(nanoseconds: 150_000_000)
    try check(state.calls == 3 && callbacks == 0, "Canceled queued work never decodes or calls stale tiles")
    await Task.detached { slow.flushDiskCache() }.value

    let corrupt = ThumbnailDiskCache(directory: root.appendingPathComponent("corrupt-cache"), budget: 2048)
    try fm.createDirectory(at: corrupt.directory, withIntermediateDirectories: true)
    try Data("broken image".utf8).write(to: corrupt.file(for: "broken"))
    let corruptResult = await Task.detached { corrupt.load(key: "broken", pixels: 320) }.value
    try check(corruptResult == nil, "Corrupt thumbnails are ignored")
    for index in 0..<4 { try Data(repeating: 0, count: 1024).write(to: corrupt.file(for: "old-\(index)")) }
    await Task.detached { corrupt.flush() }.value
    let cacheBytes = try fm.contentsOfDirectory(at: corrupt.directory, includingPropertiesForKeys: [.fileSizeKey]).reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    try check(cacheBytes <= 2048, "Persistent preview cache respects its size budget")

    let watching = PreviewTestState(), opened = DispatchSemaphore(value: 0)
    let watcher = DirectoryWatcher { url in
        watching.record(); _ = opened.wait(timeout: .now() + 0.3)
        return open(url.path, O_EVTONLY | O_CLOEXEC)
    }
    var staleChanges = 0
    let start = ProcessInfo.processInfo.systemUptime
    watcher.watch(root) { staleChanges += 1 }
    try check(ProcessInfo.processInfo.systemUptime - start < 0.1, "Slow folder monitoring never blocks the interface")
    try await until("asynchronous watcher open") { watching.calls > 0 }
    watcher.stop(); opened.signal()
    try await Task.sleep(nanoseconds: 100_000_000)
    try Data().write(to: root.appendingPathComponent("watcher-marker"))
    try await Task.sleep(nanoseconds: 250_000_000)
    try check(!watching.ranOnMain && staleChanges == 0, "Canceled slow watcher cannot install a stale subscription")
    let parent = root.appendingPathComponent("navigation", isDirectory: true)
    let child = parent.appendingPathComponent("Child", isDirectory: true)
    try fm.createDirectory(at: child, withIntermediateDirectories: true)
    let previous = browser.currentDirectory
    browser.navigate(parent)
    try await until("navigation fixture") { !browser.isLoading && browser.currentDirectory.path == parent.path }
    guard let row = browser.entries.firstIndex(where: { $0.name == "Child" }) else { throw SmokeFailure.failed("Navigation fixture missing") }
    browser.table.selectRowIndexes([row], byExtendingSelection: false)
    browser.navigate(parent, refresh: true)
    try check(browser.isLoading, "Background refresh is in flight")
    browser.openSelected()
    try await until("folder click interrupts refresh") { !browser.isLoading && browser.currentDirectory.path == child.path }
    browser.navigate(previous)
    try await until("restore previous folder") { !browser.isLoading && browser.currentDirectory.path == previous.path }
    print("Thumbnail checks passed: persistent cache, invalidation, bounded work, cancellation, inspector priority, background watcher")
}
