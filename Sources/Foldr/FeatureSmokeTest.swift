import AppKit
import ImageIO
import UniformTypeIdentifiers
import FoldrCore

@MainActor
func runFeatureSmokeTest(_ browser: BrowserPaneController) async throws {
    func check(_ value: @autoclosure () -> Bool, _ message: String) throws {
        if !value() { throw SmokeFailure.failed(message) }
    }
    func until(_ message: String, _ condition: () -> Bool) async throws {
        let end = Date().addingTimeInterval(12)
        while !condition() {
            if Date() > end { throw SmokeFailure.failed("Timed out: \(message)") }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }
    let fm = FileManager.default, previous = browser.currentDirectory
    let root = fm.temporaryDirectory.appendingPathComponent("FoldrFeatures-\(UUID().uuidString)")
    try fm.createDirectory(at: root, withIntermediateDirectories: false)
    defer { browser.terminalPane.shutdown(); try? fm.removeItem(at: root) }

    let navigation = NavigationWindow(contentRect: .zero, styleMask: [], backing: .buffered, defer: false)
    var back = 0, forward = 0
    navigation.onBack = { back += 1 }; navigation.onForward = { forward += 1 }
    navigation.handleNavigationSwipe(deltaX: 1, deltaY: 0, phase: .began, timestamp: 1)
    navigation.handleNavigationSwipe(deltaX: 0, deltaY: 0, phase: .ended, timestamp: 1.01)
    navigation.handleNavigationSwipe(deltaX: -1, deltaY: 0, phase: .began, timestamp: 2)
    navigation.handleNavigationSwipe(deltaX: -1, deltaY: 0, phase: .ended, timestamp: 2.1)
    navigation.handleNavigationSwipe(deltaX: 1, deltaY: 0, phase: [], timestamp: 3)
    navigation.handleNavigationSwipe(deltaX: 1, deltaY: 0, phase: [], timestamp: 3)
    navigation.handleNavigationSwipe(deltaX: 0, deltaY: 1, phase: [], timestamp: 4)
    try check(back == 2 && forward == 1, "Logitech-style swipe pairs, discrete gestures and duplicate suppression")
    for field in [browser.pathField, browser.search] {
        let rect = field.cell!.drawingRect(forBounds: field.bounds)
        try check(abs(rect.midY - field.bounds.midY) <= 1 && rect.height < field.bounds.height, "Input text is vertically centered")
        browser.window?.makeFirstResponder(field); field.selectText(nil)
        guard let editor = field.currentEditor() as? NSTextView else { throw SmokeFailure.failed("Input editor is missing") }
        let editorRect = field.convert(editor.bounds, from: editor)
        try check(abs(editorRect.midY - field.bounds.midY) < 3, "Editing remains vertically centered")
    }
    browser.focusFiles()

    let context = CGContext(data: nil, width: 1600, height: 1000, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.setFillColor(NSColor.systemTeal.cgColor); context.fill(CGRect(x: 0, y: 0, width: 1600, height: 1000))
    let cgImage = context.makeImage()!
    func encode(_ type: UTType, to url: URL) throws {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else { throw SmokeFailure.failed("Image encoder unavailable") }
        CGImageDestinationAddImage(destination, cgImage, nil)
        try check(CGImageDestinationFinalize(destination), "Write image fixture")
    }
    let jpeg = root.appendingPathComponent("Preview.jpg"), hif = root.appendingPathComponent("Preview.HIF"), raf = root.appendingPathComponent("Preview.RAF")
    try encode(.jpeg, to: jpeg); try encode(.heic, to: hif)
    let jpegData = try Data(contentsOf: jpeg)
    var header = Data(repeating: 0, count: 128)
    header.replaceSubrange(0..<16, with: "FUJIFILMCCD-RAW ".utf8)
    for (offset, value) in [(84, 128), (88, jpegData.count)] {
        for i in 0..<4 { header[offset+i] = UInt8(truncatingIfNeeded: value >> (8 * (3-i))) }
    }
    try (header + jpegData).write(to: raf)
    try await runThumbnailSmokeTest(browser: browser)
    // Hard links create a large folder cheaply without filling it with duplicate bytes.
    for index in 0..<1000 { try fm.linkItem(at: jpeg, to: root.appendingPathComponent(String(format: "Image-%04d.jpg", index))) }
    browser.navigate(root)
    try await until("photo folder") { !browser.isLoading && browser.currentDirectory.path == root.path && browser.entries.count == 1003 }
    let before = ThumbnailPipeline.shared.decodeCount
    browser.showTiles(); browser.window?.contentView?.layoutSubtreeIfNeeded()
    try await until("visible tiles decoded") { ThumbnailPipeline.shared.decodeCount > before }
    let visibleCount = browser.grid.collection.visibleItems().count
    try check(visibleCount > 0 && visibleCount < 100, "Collection reuses only visible tiles")
    try check(ThumbnailPipeline.shared.pendingCount <= visibleCount + 1, "Thumbnail work is bounded to visible items")
    browser.grid.collection.selectionIndexes = [0, 1, 2]; browser.grid.selectionChanged()
    try check(browser.selectedEntries.count == 3, "Grid multiselection reaches file actions")
    browser.showList(); try check(browser.selectedEntries.count == 3, "Selection survives switching to list")
    browser.showTiles(); try check(browser.grid.collection.selectionIndexes == [0, 1, 2], "Selection survives switching to tiles")
    for url in [hif, raf] {
        let row = browser.entries.firstIndex { $0.url == url }!
        browser.table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        try await until("\(url.pathExtension) inspector preview") { browser.inspector.hasImagePreview }
    }
    let originalWidth = browser.inspectorSplit.preferredInspectorWidth
    browser.inspectorSplit.setInspectorWidth(620, persist: false)
    browser.window?.contentView?.layoutSubtreeIfNeeded()
    if browser.inspector.frame.width > 450 && (browser.window?.backingScaleFactor ?? 2) >= 2 {
        try await until("sharper enlarged RAF preview") { browser.inspector.loadedPixelLimit >= 1536 }
    }
    browser.inspectorSplit.setInspectorWidth(originalWidth, persist: false)
    let sourceURLs = Array(browser.entries.prefix(3).map(\.url))
    browser.groupSelection(sourceURLs, named: "Grouped Photos", in: root)
    try await until("group selection") { !browser.isLoading && browser.selectedEntries.map(\.name) == ["Grouped Photos"] }
    try check(sourceURLs.allSatisfy { !FileSystem.exists($0) && FileSystem.exists(root.appendingPathComponent("Grouped Photos").appendingPathComponent($0.lastPathComponent)) }, "Grouping moves exactly the selected files")
    let fileMenu = NSApp.mainMenu?.items.first { $0.title == "File" }?.submenu
    let groupItem = fileMenu?.items.first { $0.action == #selector(browser.groupSelected) }
    try check(groupItem?.keyEquivalent == "g" && groupItem?.keyEquivalentModifierMask == [.command, .shift], "Cmd-Shift-G is wired to grouping")

    try check(!browser.terminalVisible && browser.terminalPane.terminal == nil, "Terminal starts hidden and creates no shell")
    browser.toggleTerminal()
    guard let terminal = browser.terminalPane.terminal else { throw SmokeFailure.failed("Terminal wasn't created") }
    func output() -> String { String(decoding: terminal.getTerminal().getBufferAsData(), as: UTF8.self) }
    try await until("interactive shell prompt") { output().contains("foldr-test") }
    terminal.send(txt: "printf '%s\\n' \"$PWD\" > terminal-cwd.txt; test -t 0 && test -t 1 && printf '\\033[32mPTY_READY\\033[0m\\n'\r")
    let cwdFile = root.appendingPathComponent("terminal-cwd.txt")
    try await until("PTY output") { FileSystem.exists(cwdFile) && output().contains("PTY_READY") }
    let cwd = try String(contentsOf: cwdFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
    try check(URL(fileURLWithPath: cwd).resolvingSymlinksInPath().path == root.resolvingSymlinksInPath().path, "Shell starts in browser directory")
    terminal.send(txt: "sleep 30\r")
    try await until("foreground job") { browser.terminalPane.hasForegroundJob }
    let pid = terminal.process.shellPid
    browser.toggleTerminal(); browser.navigate(previous)
    try await until("browse while terminal is busy") { !browser.isLoading && browser.currentDirectory == previous }
    try check(browser.terminalPane.hasForegroundJob && terminal.process.shellPid == pid, "Hiding and browsing preserve running terminal commands")
    browser.toggleTerminal(); terminal.send(txt: "\u{3}")
    try await until("Ctrl-C interrupts foreground job") { !browser.terminalPane.hasForegroundJob }
    // Use a directory containing a quote to exercise safe shell quoting.
    let quoted = try FileSystem.createFolder(named: "photo's folder", in: root)
    browser.terminalPane.setBrowserDirectory(quoted); browser.terminalPane.useFolder()
    terminal.send(txt: "\rprintf done > changed-directory.txt\r")
    try await until("cd here with apostrophe") { FileSystem.exists(quoted.appendingPathComponent("changed-directory.txt")) }
    browser.terminalPane.shutdown(); browser.toggleTerminal(); browser.showList()
    print("FEATURE CHECK PASSED: gesture pairs, centered inputs while editing, 1,003-image virtualized grid (\(visibleCount) visible tiles), HIF/RAF fixture previews, grouping, live PTY, ANSI output, Ctrl-C, session preservation and quoted paths.")
}
