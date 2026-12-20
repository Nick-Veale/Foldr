import AppKit
import ImageIO
import UniformTypeIdentifiers
import FoldrCore

@MainActor
func runCopyConflictSmokeTest(_ workspace: BrowserWindowController) async throws {
    func check(_ value: @autoclosure () -> Bool, _ message: String) throws {
        if !value() { throw SmokeFailure.failed(message) }
    }
    func until(_ message: String, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(10)
        while !condition() {
            if Date() > deadline { throw SmokeFailure.failed("Timed out: \(message)") }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }
    guard let window = workspace.window else { throw SmokeFailure.failed("Conflict checks need a window") }
    let fm = FileManager.default, originalTab = workspace.activeTab!
    let root = fm.temporaryDirectory.appendingPathComponent("FoldrCopyConflictUI-\(UUID().uuidString)")
    try fm.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: root) }
    let source = try FileSystem.createFolder(named: "Source", in: root)
    let destination = try FileSystem.createFolder(named: "Destination", in: root)
    func file(_ name: String, in directory: URL, value: String) throws -> URL {
        let url = directory.appendingPathComponent(name)
        try Data(value.utf8).write(to: url); return url
    }
    func text(_ name: String, in directory: URL = destination) throws -> String {
        try String(contentsOf: directory.appendingPathComponent(name), encoding: .utf8)
    }
    let sources = try ["a.txt", "b.txt", "c.txt", "d-new.txt"].map { try file($0, in: source, value: "incoming") }
    for name in ["a.txt", "b.txt", "c.txt"] { _ = try file(name, in: destination, value: "original") }
    let replacedText = destination.appendingPathComponent("a.txt"), date = Date(timeIntervalSince1970: 1_700_000_000)
    for url in [sources[0], replacedText] { try fm.setAttributes([.modificationDate: date], ofItemAtPath: url.path) }
    let oldTextEntry = try FileEntry(url: replacedText), textLoader = DocumentPreviewLoader()
    var oldDocument: PreviewTextDocument?
    let oldTextTicket = textLoader.request(oldTextEntry) { oldDocument = $0 }; defer { oldTextTicket.cancel() }
    try await until("original text preview") { oldDocument != nil }
    workspace.newTab(); let tab = workspace.activeTab!, browser = workspace.activePane!
    let presenter = workspace.copyConflicts
    defer { presenter.cancelAll(); workspace.selectTab(originalTab); workspace.closeTab(tab) }
    browser.setViewMode(.list, persist: false); browser.navigate(destination)
    try await until("copy destination") { !browser.isLoading && browser.currentDirectory.path == destination.path }
    var outcome: Bool?
    func begin(_ urls: [URL]) {
        outcome = nil
        browser.transferFiles(urls, into: browser.currentDirectory, move: false, completion: { outcome = $0 })
    }
    func sheet() async throws -> NSAlert {
        try await until("conflict sheet") { presenter.activeAlert != nil && window.attachedSheet === presenter.activeAlert?.window }
        let alert = presenter.activeAlert!
        try check(alert.buttons.map(\.title) == ["Replace", "Skip", "Cancel"], "Classic conflict choices are present")
        try check(alert.suppressionButton?.state == .off, "Each new prompt starts without a batch rule")
        try check(alert.suppressionButton?.title.contains("remaining conflicts") == true, "Checkbox explains its scope")
        try check(alert.buttons[2].keyEquivalent == "\u{1b}", "Escape cancels the remaining copy")
        return alert
    }
    func choose(_ alert: NSAlert, _ index: Int, all: Bool = false) async throws {
        alert.suppressionButton?.state = all ? .on : .off
        alert.buttons[index].performClick(nil)
        try await until("sheet response") { presenter.activeAlert !== alert }
    }
    func finished() async throws {
        try await until("copy completion") { outcome != nil && !browser.isPerformingOperation && !browser.isLoading && window.attachedSheet == nil }
    }
    let firstCount = presenter.presentationCount
    begin(sources)
    let first = try await sheet()
    try check(first.informativeText.contains(source.path) && first.informativeText.contains(destination.path), "Conflict shows both paths")
    let independentRead = try await DirectoryReader().list(source, showHidden: false)
    try check(independentRead.count == 4 && browser.isPerformingOperation, "Directory work remains responsive while the worker waits for a decision")
    try await choose(first, 0)
    let second = try await sheet()
    let replaced = try text("a.txt")
    try check(replaced == "incoming", "Replace finishes before the next conflict is presented")
    let newTextEntry = try FileEntry(url: replacedText)
    try check(oldTextEntry.size == newTextEntry.size && oldTextEntry.modified == newTextEntry.modified, "Replacement fixture preserves size and date")
    var newDocument: PreviewTextDocument?
    let newTextTicket = textLoader.request(newTextEntry) { newDocument = $0 }; defer { newTextTicket.cancel() }
    try await until("replacement text preview") { newDocument != nil }
    try check(newDocument?.preview.text == "incoming" && oldDocument?.preview.text == "original", "Same-size/date text replacements invalidate the preview")
    try await until("replacement metadata in listing") { browser.entries.contains { $0.url == replacedText && $0.previewVersion == newTextEntry.previewVersion } }
    try await choose(second, 1, all: true)
    try await finished()
    try check(outcome == true && presenter.presentationCount == firstCount + 2, "Skip all suppresses only remaining conflicts")
    let skippedB = try text("b.txt"), skippedC = try text("c.txt"), copiedD = try text("d-new.txt")
    try check(skippedB == "original" && skippedC == "original" && copiedD == "incoming", "Skipped items stay intact and nonconflicting files still copy")

    begin([sources[0]])
    let fresh = try await sheet()
    try await choose(fresh, 2)
    try await finished()
    try check(outcome == false && presenter.presentationCount == firstCount + 3, "A new batch asks again; Cancel is not reported as success")
    try check(workspace.fileTransfers.isEmpty && !browser.transferProgress.isWorking, "Cancellation clears progress without an error sheet")

    let beforeReplaceAll = presenter.presentationCount
    begin(Array(sources.prefix(3)))
    try await choose(try await sheet(), 0, all: true)
    try await finished()
    try check(outcome == true && presenter.presentationCount == beforeReplaceAll + 1, "Replace all needs one decision")
    for name in ["a.txt", "b.txt", "c.txt"] {
        let contents = try text(name); try check(contents == "incoming", "All approved replacements complete")
    }

    let prefix = try file("0-before.txt", in: source, value: "completed before cancel")
    let later = try file("z-after.txt", in: source, value: "should not copy")
    begin([prefix, sources[0], later])
    try await choose(try await sheet(), 2, all: true)
    try await finished()
    try check(outcome == false && FileSystem.exists(destination.appendingPathComponent("0-before.txt")), "Cancel preserves files already copied")
    try check(!FileSystem.exists(destination.appendingPathComponent("z-after.txt")), "Cancel stops later items, even with the checkbox checked")

    let folder = try FileSystem.createFolder(named: "Album", in: source)
    let oldFolder = try FileSystem.createFolder(named: "Album", in: destination)
    _ = try file("new.txt", in: folder, value: "new")
    _ = try file("old.txt", in: oldFolder, value: "old")
    begin([folder])
    let folderPrompt = try await sheet()
    try check(folderPrompt.informativeText.contains("entire contents"), "Folder replacement explains that contents are not merged")
    try await choose(folderPrompt, 0); try await finished()
    try check(FileSystem.exists(oldFolder.appendingPathComponent("new.txt")) && !FileSystem.exists(oldFolder.appendingPathComponent("old.txt")), "Folder replacement matches the choice")

    // Identical size/mtime must not reuse either memory or persisted thumbnails.
    func png(_ color: NSColor) -> Data {
        let context = CGContext(data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(color.cgColor); context.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
        let data = NSMutableData(), output = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(output, context.makeImage()!, nil); precondition(CGImageDestinationFinalize(output))
        return data as Data
    }
    var red = png(.red), blue = png(.blue)
    let bytes = max(red.count, blue.count)
    red.append(Data(repeating: 0, count: bytes - red.count)); blue.append(Data(repeating: 0, count: bytes - blue.count))
    let fromImage = source.appendingPathComponent("color.png"), toImage = destination.appendingPathComponent("color.png")
    try red.write(to: toImage); try blue.write(to: fromImage)
    for url in [fromImage, toImage] { try fm.setAttributes([.modificationDate: date], ofItemAtPath: url.path) }
    let cacheURL = root.appendingPathComponent("thumbnail-cache"), pipeline = ThumbnailPipeline(cacheDirectory: cacheURL)
    let oldImageEntry = try FileEntry(url: toImage)
    var oldImage: PhotoThumbnail?
    let oldImageTicket = pipeline.request(oldImageEntry, pixels: 320) { oldImage = $0 }; defer { oldImageTicket.cancel() }
    try await until("original image preview") { oldImage != nil }
    await Task.detached { pipeline.flushDiskCache() }.value
    begin([fromImage]); try await choose(try await sheet(), 0); try await finished()
    let newImageEntry = try FileEntry(url: toImage)
    try check(oldImageEntry.size == newImageEntry.size && oldImageEntry.modified == newImageEntry.modified, "Image fixture preserves size and date")
    let freshPipeline = ThumbnailPipeline(cacheDirectory: cacheURL)
    var newImage: PhotoThumbnail?, freshImage: PhotoThumbnail?
    let newImageTicket = pipeline.request(newImageEntry, pixels: 320) { newImage = $0 }
    let freshImageTicket = freshPipeline.request(newImageEntry, pixels: 320) { freshImage = $0 }
    defer { newImageTicket.cancel(); freshImageTicket.cancel() }
    try await until("replacement image previews") { newImage != nil && freshImage != nil }
    let oldPixels = oldImage!.bitmap.dataProvider!.data! as Data
    try check(newImage!.bitmap.dataProvider!.data! as Data != oldPixels && freshImage!.bitmap.dataProvider!.data! as Data != oldPixels,
              "Neither memory nor disk caches return the old replacement image")
    try check(pipeline.decodeCount == 2, "The in-memory cache decodes the replacement")

    // Two independent transfers must queue their questions behind another sheet.
    let otherDestination = try FileSystem.createFolder(named: "OtherDestination", in: root)
    _ = try file("a.txt", in: destination, value: "original")
    _ = try file("a.txt", in: otherDestination, value: "original")
    workspace.newPane(); let other = workspace.activePane!
    other.navigate(otherDestination)
    try await until("other pane") { !other.isLoading && other.currentDirectory.path == otherDestination.path }
    var otherOutcome: Bool?
    let blocker = NSAlert(); blocker.messageText = "Fixture sheet"; blocker.addButton(withTitle: "Continue")
    blocker.beginSheetModal(for: window, completionHandler: { _ in })
    try await until("fixture sheet") { window.attachedSheet === blocker.window }
    let beforeQueued = presenter.presentationCount
    begin([sources[0]])
    other.transferFiles([sources[0]], into: otherDestination, move: false, completion: { otherOutcome = $0 })
    try await until("both transfers waiting") {
        browser.transferProgress.title.stringValue.contains("Waiting") && other.transferProgress.title.stringValue.contains("Waiting")
    }
    try check(presenter.presentationCount == beforeQueued && presenter.activeAlert == nil, "Copy questions wait for an existing sheet")
    blocker.buttons[0].performClick(nil)
    try await choose(try await sheet(), 1, all: true)
    try await choose(try await sheet(), 0)
    try await until("both queued transfers finish") { outcome != nil && otherOutcome != nil && !browser.isLoading && !other.isLoading && !browser.isPerformingOperation && !other.isPerformingOperation }
    try check(presenter.presentationCount == beforeQueued + 2, "A batch checkbox never answers another transfer's question")
    let queuedContents = try [text("a.txt"), text("a.txt", in: otherDestination)].sorted()
    try check(queuedContents == ["incoming", "original"], "Queued transfers get independent decisions")

    // Dismissing queued work must release every waiting filesystem worker.
    outcome = nil; otherOutcome = nil
    begin([sources[0]])
    other.transferFiles([sources[0]], into: otherDestination, move: false, completion: { otherOutcome = $0 })
    try await until("pending cancellations") { browser.transferProgress.title.stringValue.contains("Waiting") && other.transferProgress.title.stringValue.contains("Waiting") }
    presenter.cancelAll()
    try await until("all workers released") { outcome != nil && otherOutcome != nil && !browser.isPerformingOperation && !other.isPerformingOperation && workspace.fileTransfers.isEmpty && window.attachedSheet == nil }
    try check(outcome == false && otherOutcome == false && presenter.activeAlert == nil, "Cancel resolves active and queued questions exactly once")
    print("COPY CONFLICT UI PASSED: Replace/Skip/Cancel, batch-only checkbox, fresh batches, partial cancellation, folder replacement, refreshed text/image caches, queued sheets, responsive workers, and progress cleanup.")
}
