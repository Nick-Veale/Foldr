import AppKit
import FoldrCore

@MainActor
func runFolderPreviewSmokeTest(_ browser: BrowserPaneController) async throws {
    func check(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        if !condition() { throw SmokeFailure.failed(message) }
    }
    func until(_ message: String, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(10)
        while !condition() {
            if Date() > deadline { throw SmokeFailure.failed("Timed out: \(message)") }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("FoldrFolderUI-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    defer { browser.inspector.show([]); try? FileManager.default.removeItem(at: root) }
    let contents = try FileSystem.createFolder(named: "Contents", in: root)
    let empty = try FileSystem.createFolder(named: "Empty", in: root)
    let large = try FileSystem.createFolder(named: "Large", in: root)
    let child = try FileSystem.createFolder(named: "Z Child", in: contents)
    for name in ["file10.txt", "file2.txt", ".hidden"] { try Data("fixture".utf8).write(to: contents.appendingPathComponent(name)) }
    try Data().write(to: child.appendingPathComponent("nested.txt"))
    for index in 0..<(FolderPreviewSnapshot.itemLimit + 5) { try Data().write(to: large.appendingPathComponent("item\(index).txt")) }
    try await until("initial listing") { !browser.isLoading }
    let original = browser.currentDirectory, originalMode = browser.viewMode
    browser.setViewMode(.list, persist: false); browser.inspectorSplit.setInspectorHidden(false)
    func select(_ url: URL) async throws {
        browser.navigate(root, selecting: [url])
        try await until("folder selection") { !browser.isLoading && browser.inspector.previewedURL == url && browser.inspector.hasFolderPreview }
    }
    let inspector = browser.inspector
    try await select(contents)
    try check(inspector.folderContents.items.map(\.name) == ["Z Child", "file2.txt", "file10.txt"], "Folder preview is shallow, naturally sorted, and folders first")
    try check(inspector.previewDetail == "3 items", "Folder count describes visible immediate children")
    browser.toggleHidden()
    try await until("hidden preview entries") { inspector.hasFolderPreview && inspector.folderContents.items.contains { $0.name == ".hidden" } }
    browser.toggleHidden()
    try await until("hidden preview entries removed") { inspector.hasFolderPreview && inspector.folderContents.items.count == 3 }
    // A single visible-folder watcher keeps the bounded sample fresh.
    try await Task.sleep(nanoseconds: 250_000_000)
    let added = contents.appendingPathComponent("added.txt")
    try Data("new file".utf8).write(to: added)
    try await until("live folder preview") { inspector.folderContents.items.contains { $0.url == added } }
    inspector.applyTheme()
    try check(inspector.folderContents.items.contains { $0.url == added }, "Theme updates preserve contents")
    browser.inspectorSplit.setInspectorHidden(true)
    try Data().write(to: contents.appendingPathComponent("while-hidden.txt"))
    browser.inspectorSplit.setInspectorHidden(false)
    try await until("folder refreshed after hiding") { inspector.hasFolderPreview && inspector.folderContents.items.contains { $0.name == "while-hidden.txt" } }
    let row = inspector.folderContents.items.firstIndex(where: { $0.url == added })!
    inspector.folderContents.reveal(row: row)
    try await until("preview item revealed in browser") { !browser.isLoading && browser.currentDirectory.path == contents.path && browser.selectedEntries.map(\.url) == [added] }
    try await until("revealed file gets text preview") { inspector.hasTextPreview }
    try check(!inspector.hasFolderPreview, "Revealing a child switches to its file preview")
    try await select(empty)
    try check(inspector.folderContents.items.isEmpty && inspector.previewDetail == "0 items", "Empty folder has an explicit zero-item preview")
    try await select(large)
    try check(inspector.folderContents.items.count == FolderPreviewSnapshot.itemLimit && inspector.previewDetail.contains("open folder for all"), "Large previews are capped and labeled")
    inspector.show([try FileEntry(url: contents), try FileEntry(url: empty)])
    try check(!inspector.hasFolderPreview && inspector.folderContents.items.isEmpty, "Multiselection clears the folder preview")
    let loader = FolderPreviewLoader { url, hidden, operation in
        if url == large { Thread.sleep(forTimeInterval: 0.5) }
        if url == empty { throw CocoaError(.fileReadNoPermission) }
        return try FolderPreviewSnapshot.read(url, showHidden: hidden)
    }
    let probe = PreviewPane(folders: loader)
    defer { probe.closePreview() }
    probe.show([try FileEntry(url: large)])
    try await Task.sleep(nanoseconds: 150_000_000)
    probe.show([try FileEntry(url: contents)])
    try await until("new folder overtakes slow preview") { probe.hasFolderPreview }
    try await Task.sleep(nanoseconds: 550_000_000)
    try check(probe.previewedURL == contents && probe.folderContents.items.contains { $0.url == added }, "A cancelled folder result cannot replace the new selection")
    probe.show([try FileEntry(url: empty)])
    try await until("unreadable folder fallback") { probe.previewDetail == "Folder preview unavailable" }
    try check(probe.folderContents.items.isEmpty, "Read error does not show stale contents")
    browser.setViewMode(originalMode, persist: false); browser.navigate(original)
    try await until("restored browser") { !browser.isLoading }
    print("FOLDER PREVIEW UI PASSED: shallow sorted contents, hidden setting, live refresh, reveal, empty/large folders, themes, hide/show, cancellation, and read errors")
}
