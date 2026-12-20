import AppKit
import FoldrCore

enum SmokeFailure: Error, CustomStringConvertible {
    case failed(String)
    var description: String { switch self { case .failed(let text): return text } }
}

@MainActor
func runSmokeTest(_ browser: BrowserPaneController) async throws {
    browser.setGrid(false, persist: false)
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("FoldrUI-\(UUID().uuidString)")
    try fm.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: root) }
    let child = try FileSystem.createFolder(named: "Child", in: root)
    let file = root.appendingPathComponent("sample.txt")
    try Data("A small test file.".utf8).write(to: file)
    try Data("hidden".utf8).write(to: root.appendingPathComponent(".hidden"))
    func check(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        guard condition() else { throw SmokeFailure.failed(message) }
    }
    func until(_ message: String, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(8)
        while !condition() {
            guard Date() < deadline else { throw SmokeFailure.failed("Timed out: \(message), loading=\(browser.isLoading), path=\(browser.currentDirectory.path), rows=\(browser.entries.count)") }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }
    browser.navigate(root)
    try await until("initial listing") { !browser.isLoading && browser.currentDirectory.path == root.standardizedFileURL.path }
    try check(browser.entries.map(\.name) == ["Child", "sample.txt"], "Initial listing / folders first")
    try check(browser.pathField.stringValue == root.path, "Full path bar")
    browser.window?.setContentSize(NSSize(width: 1180, height: 720))
    try await Task.sleep(nanoseconds: 150_000_000)
    // A desktop tiling manager may adjust the requested size. Check our layout
    // follows the actual window instead of asserting control over the desktop.
    try check(browser.window?.contentView?.bounds.size == browser.window?.frame.size, "Content follows the actual window size")
    try check(browser.crtOverlay.frame.size == browser.window?.contentView?.bounds.size, "CRT layer follows window resizing")
    browser.table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
    browser.openSelected()
    try await until("open child") { !browser.isLoading && browser.currentDirectory.path == child.standardizedFileURL.path }
    try check(browser.entries.isEmpty, "Empty folder")
    browser.goBack()
    try await until("back") { !browser.isLoading && browser.currentDirectory.path == root.standardizedFileURL.path }
    browser.goForward()
    try await until("forward") { !browser.isLoading && browser.currentDirectory.path == child.standardizedFileURL.path }
    browser.goUp()
    try await until("parent") { !browser.isLoading && browser.currentDirectory.path == root.standardizedFileURL.path }
    func sideButton(_ number: UInt32, type: CGEventType = .otherMouseUp) throws {
        guard let raw = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: .zero, mouseButton: CGMouseButton(rawValue: number)!),
              let event = NSEvent(cgEvent: raw) else { throw SmokeFailure.failed("Couldn't create mouse side-button event") }
        browser.window?.sendEvent(event)
    }
    try sideButton(3)
    try await until("mouse back climbs the tree") { !browser.isLoading && browser.currentDirectory.path == root.deletingLastPathComponent().standardizedFileURL.path }
    try sideButton(4, type: .otherMouseDown)
    try check(!browser.isLoading, "Mouse down doesn't double-trigger navigation")
    try sideButton(4)
    try await until("mouse forward") { !browser.isLoading && browser.currentDirectory.path == root.standardizedFileURL.path }
    browser.toggleHidden()
    try await until("hidden files") { !browser.isLoading && browser.entries.count == 3 }
    browser.toggleHidden()
    try await until("hide hidden files") { !browser.isLoading && browser.entries.count == 2 }

    browser.search.stringValue = "SAMPLE"
    browser.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: browser.search))
    try await until("filter") { browser.entries.count == 1 }
    try check(browser.entries[0].name == "sample.txt", "Case insensitive filename filtering")
    browser.search.stringValue = ""
    browser.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: browser.search))
    try await until("clear filter") { browser.entries.count == 2 }
    let outline = browser.sidebar.outline
    if let node = (0..<outline.numberOfRows).compactMap({ outline.item(atRow: $0) as? TreeNode }).first(where: { $0.url.path == "/" }) {
        outline.expandItem(node)
        try await until("lazy folder tree") { node.loaded }
        try check(!node.children.isEmpty && outline.numberOfRows > 2, "Expanded tree rows are visible")
    } else { throw SmokeFailure.failed("Tree root missing") }

    // Save and restore the user's clipboard, including all available data types.
    let pasteboard = NSPasteboard.general
    let saved: [[NSPasteboard.PasteboardType: Data]] = (pasteboard.pasteboardItems ?? []).map { item in
        Dictionary(uniqueKeysWithValues: item.types.compactMap { type in item.data(forType: type).map { (type, $0) } })
    }
    defer {
        pasteboard.clearContents()
        pasteboard.writeObjects(saved.map { data in let item = NSPasteboardItem(); data.forEach { item.setData($0.value, forType: $0.key) }; return item })
    }
    guard let row = browser.entries.firstIndex(where: { $0.name == "sample.txt" }) else { throw SmokeFailure.failed("File row missing") }
    browser.table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
    NSApp.activate(ignoringOtherApps: true); browser.window?.makeKeyAndOrderFront(nil)
    try await until("key window") { browser.window?.isKeyWindow == true }
    try check(browser.window?.makeFirstResponder(browser.table) == true, "File table can receive keyboard commands")
    try check(NSApp.sendAction(#selector(browser.copy(_:)), to: nil, from: nil), "Copy responder chain")
    browser.navigate(child)
    try await until("paste destination") { !browser.isLoading && browser.currentDirectory.path == child.path }
    browser.paste(nil)
    try await until("paste copied file") { !browser.isLoading && !browser.isPerformingOperation && browser.entries.contains { $0.name == "sample.txt" } }
    let copiedContents = try String(contentsOf: child.appendingPathComponent("sample.txt"), encoding: .utf8)
    try check(copiedContents == "A small test file.", "Copied file contents")
    try check(browser.selectedEntries.map(\.name) == ["sample.txt"], "New copy is selected")
    browser.navigate(root, selecting: [file])
    try await until("return after paste") { !browser.isLoading && browser.currentDirectory.path == root.path }
    let originalTheme = AppearanceSettings.shared.theme, originalCRT = AppearanceSettings.shared.crtIntensity
    defer { AppearanceSettings.shared.setTheme(originalTheme, persist: false); AppearanceSettings.shared.setCRT(originalCRT, persist: false) }
    let selection = browser.selectedEntries.map(\.url)
    let listing = browser.entries
    browser.showAppearance()
    try check(browser.appearanceController.picker.numberOfItems == AppTheme.allCases.count, "Theme picker contains every theme")
    for theme in AppTheme.allCases {
        AppearanceSettings.shared.setTheme(theme, persist: false)
        try check(browser.entries == listing && browser.selectedEntries.map(\.url) == selection, "Theme switch preserves files and selection")
        try check(browser.table.backgroundColor == theme.palette.color(.paper), "Theme reaches the native file list")
        try check(browser.appearanceController.picker.titleOfSelectedItem == theme.title, "Open picker follows the active theme")
    }
    browser.showAppearance()
    AppearanceSettings.shared.setCRT(0, persist: false)
    try check(browser.crtOverlay.isHidden, "CRT off is fully disabled")
    AppearanceSettings.shared.setCRT(1, persist: false)
    try check(!browser.crtOverlay.isHidden && browser.crtOverlay.hitTest(.zero) == nil, "CRT overlay never intercepts mouse input")
    try check(browser.entries == listing && browser.selectedEntries.map(\.url) == selection, "CRT adjustment preserves list state")
    let preferencesName = "FoldrAppearanceTest-\(UUID().uuidString)"
    let preferences = UserDefaults(suiteName: preferencesName)!
    defer { preferences.removePersistentDomain(forName: preferencesName) }
    let savedAppearance = AppearanceSettings(defaults: preferences)
    savedAppearance.setTheme(.everforest); savedAppearance.setCRT(0.73)
    let restoredAppearance = AppearanceSettings(defaults: preferences)
    try check(restoredAppearance.theme == .everforest && restoredAppearance.crtIntensity == 0.73, "Appearance settings survive restart")
    let external = root.appendingPathComponent("external.txt")
    try Data("watcher".utf8).write(to: external)
    try await until("filesystem watcher") { browser.entries.contains { $0.name == "external.txt" } }
    browser.pathField.stringValue = "Child"
    browser.enteredPath()
    try await until("relative path") { !browser.isLoading && browser.currentDirectory.path == child.standardizedFileURL.path }
    browser.pathField.stringValue = root.path
    browser.enteredPath()
    try await until("absolute path") { !browser.isLoading && browser.currentDirectory.path == root.standardizedFileURL.path }
    browser.toggleInspector(); try check(browser.inspector.isHidden, "Hide inspector")
    browser.toggleInspector(); try check(!browser.inspector.isHidden, "Show inspector")
    try await runInspectorSmokeTest(browser)
    try await runDocumentPreviewSmokeTest(browser)
    try await runFolderPreviewSmokeTest(browser)
    try await runFolderNavigationSmokeTest(browser)
    try await runFeatureSmokeTest(browser)
    try await runPhotosSmokeTest(browser)
    try await runPhotoSelectionSmokeTest(browser)
    if let index = CommandLine.arguments.firstIndex(of: "--network-path"), CommandLine.arguments.indices.contains(index+1) {
        let share = URL(fileURLWithPath: CommandLine.arguments[index+1], isDirectory: true)
        browser.navigate(share)
        try await until("read-only network browsing") { !browser.isLoading && browser.currentDirectory.path == share.path }
        try await until("mounted share in sidebar") { browser.sidebar.mountedLocations.contains { $0.url.path == share.path && $0.isNetwork } }
        print("NETWORK CHECK PASSED: browsed mounted share and found it in the sidebar (\(browser.entries.count) items; no network files modified).")
    }
    print("UI SMOKE PASSED: path, navigation, mouse back/forward, hidden files, filter, lazy tree, clipboard, copy/paste, watcher, inspector, all themes, CRT off/on, input pass-through, persisted preferences.")
}
