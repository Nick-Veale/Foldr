import AppKit
import Quartz
import ImageIO
import UniformTypeIdentifiers
import FoldrCore

@MainActor
func runPhotosSmokeTest(_ browser: BrowserWindowController) async throws {
    func check(_ value: @autoclosure () -> Bool, _ message: String) throws {
        if !value() { throw SmokeFailure.failed(message) }
    }
    func until(_ message: String, _ condition: () -> Bool) async throws {
        let end = Date().addingTimeInterval(10)
        while !condition() {
            if Date() > end { throw SmokeFailure.failed("Timed out: \(message), path=\(browser.currentDirectory.path), rows=\(browser.entries.map(\.name))") }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }
    let fm = FileManager.default, previous = browser.currentDirectory
    let root = fm.temporaryDirectory.appendingPathComponent("FoldrPhotosUI-\(UUID().uuidString)")
    try fm.createDirectory(at: root, withIntermediateDirectories: false)
    defer { browser.rawCleanupController?.closeSheet(); try? fm.removeItem(at: root) }
    let context = CGContext(data: nil, width: 800, height: 500, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.setFillColor(NSColor.systemOrange.cgColor); context.fill(CGRect(x: 0, y: 0, width: 800, height: 500))
    let image = context.makeImage()!
    for (name, type) in [("DSCF0001.HIF", UTType.heic), ("DSCF0001.JPG", .jpeg), ("DSCF0002.JPG", .jpeg), ("DSCF0003.jpg", .jpeg)] {
        let url = root.appendingPathComponent(name)
        let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, image, nil)
        try check(CGImageDestinationFinalize(destination), "Create photo fixture")
    }
    for name in ["DSCF0001.RAF", "DSCF0002.rAf", "Orphan.RAF", "notes.txt"] { try Data(name.utf8).write(to: root.appendingPathComponent(name)) }
    let album = try FileSystem.createFolder(named: "Album", in: root)
    browser.setViewMode(.list, persist: false); browser.navigate(root)
    try await until("full photo fixture list") { !browser.isLoading && browser.currentDirectory.path == root.path && browser.entries.count == 9 }
    let raw = root.appendingPathComponent("DSCF0001.RAF"), hif = root.appendingPathComponent("DSCF0001.HIF")
    browser.table.selectRowIndexes(IndexSet(integer: browser.entries.firstIndex { $0.url == raw }!), byExtendingSelection: false)
    browser.setViewMode(.photos, persist: false)
    try await until("grouped Photos listing") { browser.entries.count == 4 }
    try check(browser.entries.map(\.name) == ["Album", "DSCF0001.HIF", "DSCF0002.JPG", "DSCF0003.jpg"], "One rendered photo per filename, folders retained")
    try check(browser.selectedEntries.map(\.url) == [hif], "Selected RAW maps to its HIF companion")
    try await until("HIF representative preview") { browser.inspector.hasImagePreview && browser.inspector.previewedURL == hif }
    browser.window?.contentView?.layoutSubtreeIfNeeded(); browser.focusFiles()
    let right = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                windowNumber: browser.window!.windowNumber, context: nil,
                                characters: String(UnicodeScalar(NSRightArrowFunctionKey)!), charactersIgnoringModifiers: String(UnicodeScalar(NSRightArrowFunctionKey)!), isARepeat: false, keyCode: 124)!
    browser.grid.collection.keyDown(with: right)
    print("PHOTOS ARROW: grid=\(browser.grid.collection.selectionIndexes), selected=\(browser.selectedEntries.map(\.name))"); fflush(stdout)
    try await until("next photo via keyboard") { browser.selectedEntries.map(\.name) == ["DSCF0002.JPG"] }
    try check(browser.inspector.previewedURL?.lastPathComponent == "DSCF0002.JPG", "Arrow navigation skips the RAW")
    browser.grid.collection.selectionIndexes = [1, 2]; browser.grid.selectionChanged(); browser.copy(nil)
    let copied = NSPasteboard.general.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
    try check(copied?.map(\.lastPathComponent) == ["DSCF0001.HIF", "DSCF0002.JPG"], "Copy includes only the displayed photos")
    browser.toggleQuickLook()
    try check(browser.numberOfPreviewItems(in: nil) == 2, "Quick Look receives selected representatives")
    for index in 0..<2 { try check((browser.previewPanel(nil, previewItemAt: index) as? NSURL)?.pathExtension?.lowercased() != "raf", "Quick Look excludes RAWs") }
    QLPreviewPanel.shared()?.orderOut(nil); browser.window?.makeKeyAndOrderFront(nil)
    browser.table.selectRowIndexes([1], byExtendingSelection: false); browser.showRawCompanion()
    try await until("reveal companion") { browser.viewMode == .list && browser.entries.count == 9 && browser.selectedEntries.map(\.url) == [raw] }
    browser.setViewMode(.photos, persist: false)
    try await until("return to Photos") { browser.entries.count == 4 }
    browser.search.stringValue = ".HIF"
    browser.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: browser.search))
    try await until("filter Photos") { browser.entries.count == 1 }
    browser.showRawCompanion()
    // The filter still applies in List; reveal should clear it so the RAW is visible.
    try await until("reveal RAW through a preview-only filter") { browser.selectedEntries.map(\.url) == [raw] }
    browser.setViewMode(.photos, persist: false)
    try await until("reset Photos listing") { browser.entries.count == 4 }
    browser.showRawCleanup()
    guard let cleanup = browser.rawCleanupController, let sheet = cleanup.window else { throw SmokeFailure.failed("Cleanup sheet missing") }
    try await until("cleanup sheet visible") { sheet.isVisible && browser.window?.attachedSheet === sheet }
    sheet.contentView?.layoutSubtreeIfNeeded()
    func verifyControls(_ view: NSView) throws {
        if view is NSButton, let rootView = sheet.contentView {
            let rect = rootView.convert(view.bounds, from: view)
            try check(rootView.bounds.contains(rect), "Cleanup buttons fit inside sheet: \(rect), root=\(rootView.bounds)")
        }
        for child in view.subviews { try verifyControls(child) }
    }
    try verifyControls(sheet.contentView!)
    cleanup.copyPreview(); try check(NSPasteboard.general.string(forType: .string) == cleanup.commands.preview, "Preview command copied exactly")
    cleanup.copyRemoval(); try check(NSPasteboard.general.string(forType: .string) == cleanup.commands.removal, "Removal command copied exactly")
    try check(cleanup.commands.directory.path == root.path, "Cleanup command anchors to the browsed directory")
    let remaining = try FileSystem.list(root)
    try check(remaining.count == 9, "Opening and copying cleanup does not modify files")
    cleanup.closeSheet()
    try check(browser.rawCleanupController == nil, "Cleanup sheet closes cleanly")
    browser.navigate(album)
    try await until("browse folder in Photos") { !browser.isLoading && browser.currentDirectory.path == album.path && browser.entries.isEmpty }
    browser.goBack()
    try await until("back preserves Photos") { !browser.isLoading && browser.currentDirectory.path == root.path && browser.entries.count == 4 }
    browser.setViewMode(.list, persist: false); browser.navigate(previous)
    try await until("restore browsing") { !browser.isLoading && browser.currentDirectory.path == previous.path }
    print("PHOTOS CHECK PASSED: grouped HIF/JPG tiles, RAW selection mapping, arrow navigation, previews, copy/Quick Look representatives, filtered companion reveal, recursive command clipboard, copy-only modal, folder navigation.")
}
