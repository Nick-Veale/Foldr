import AppKit
import Carbon

@MainActor
func runFileBrowserIntegrationSmokeTest(_ workspace: BrowserWindowController, integration: FileBrowserIntegration) async throws {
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
    let associations: [[String: Any]] = [
        ["LSHandlerContentType": "public.jpeg", "LSHandlerRoleAll": "example.photo", "custom": 42],
        ["LSHandlerContentType": "public.folder", "LSHandlerRoleAll": "example.old"],
        ["LSHandlerURLScheme": "https", "LSHandlerRoleAll": "example.browser"],
        ["LSHandlerContentType": "public.folder", "LSHandlerRoleViewer": "example.duplicate"]
    ]
    let changed = DefaultFileBrowser.replacingFolderHandler(in: associations, with: "app.foldr.mac")
    try check(changed.count == 3 && NSDictionary(dictionary: changed[0]).isEqual(to: associations[0])
        && NSDictionary(dictionary: changed[1]).isEqual(to: associations[2])
        && changed[2]["LSHandlerRoleAll"] as? String == "app.foldr.mac", "Default browser preserves unrelated associations and removes duplicate folder entries")
    let restored = DefaultFileBrowser.replacingFolderHandler(in: changed, with: DefaultFileBrowser.finderID)
    try check(restored.count == 3 && restored[2]["LSHandlerRoleAll"] as? String == DefaultFileBrowser.finderID,
        "Switching back changes only the folder association")
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("FoldrExternal-\(UUID().uuidString)", isDirectory: true)
    let folder = root.appendingPathComponent("Photos ' Ω", isDirectory: true)
    let other = root.appendingPathComponent("Other", isDirectory: true)
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    try fm.createDirectory(at: other, withIntermediateDirectories: true)
    let raw = folder.appendingPathComponent("photo.RAF"), hidden = folder.appendingPathComponent(".hidden.txt")
    for file in [raw, hidden] { try Data("fixture".utf8).write(to: file) }
    defer { try? fm.removeItem(at: root) }

    // Events can arrive before AppDelegate creates its window. Preserve them.
    let queued = FileBrowserIntegration()
    queued.open([folder])
    try await Task.sleep(nanoseconds: 80_000_000)
    let initialCount = workspace.tabs.count
    queued.attach(to: workspace)
    try await until("queued launch folder") { workspace.activePane.currentDirectory == folder && !workspace.activePane.isLoading }
    try check(workspace.tabs.count == initialCount, "Cold launch reuses its initial pane")
    let source = workspace.activePane!
    let originalTab = workspace.activeTab!

    // Exercise the delegate and reveal-event payload handling. Launch Services
    // delivery is checked separately with a registered app bundle.
    func send(_ urls: [URL], reveal: Bool, single: Bool = false) async throws {
        if !reveal { (NSApp.delegate as! AppDelegate).application(NSApp, open: urls); return }
        do {
            let event = NSAppleEventDescriptor(eventClass: AEEventClass(reveal ? kAEMiscStandards : kCoreEventClass),
                eventID: AEEventID(reveal ? kAEMakeObjectsVisible : kAEOpenDocuments),
                targetDescriptor: NSAppleEventDescriptor.currentProcess(),
                returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
            let files = NSAppleEventDescriptor.list()
            for (index, url) in urls.enumerated() { files.insert(NSAppleEventDescriptor(fileURL: url), at: index + 1) }
            event.setParam(single ? files.atIndex(1)! : files, forKeyword: AEKeyword(keyDirectObject))
            integration.reveal(event, withReplyEvent: .null())
        }
    }
    try await send([other], reveal: false)
    try await until("open document event") { workspace.activePane.currentDirectory == other && !workspace.activePane.isLoading }
    try check(workspace.tabs.count == initialCount + 1 && source.currentDirectory == folder, "New external folder preserves existing pane")
    workspace.selectTab(originalTab)
    source.setViewMode(.photos, persist: false)
    source.search.stringValue = "no-match"
    try await send([raw, hidden, raw], reveal: true)
    try await until("reveal files") { !source.isLoading && Set(source.selectedEntries.map(\.url)) == Set([raw, hidden]) }
    try check(workspace.activePane === source && source.viewMode == .list && source.search.stringValue.isEmpty,
        "Reveal reuses pane, clears filter, exposes RAW and hidden files")
    try check(workspace.tabs.count == initialCount + 1, "Repeated reveal does not duplicate tabs")
    try await send([folder], reveal: true, single: true)
    try await until("reveal folder in parent") { workspace.activePane.currentDirectory == root && workspace.activePane.selectedEntries.map(\.url) == [folder] }

    // Incoming requests wait for rename/confirmation sheets to finish.
    let alert = NSAlert(); alert.messageText = "Integration test"; alert.addButton(withTitle: "Done")
    alert.beginSheetModal(for: workspace.window!) { _ in }
    integration.open([other])
    try await Task.sleep(nanoseconds: 150_000_000)
    try check(workspace.activePane.currentDirectory == root, "Incoming folder does not navigate behind a sheet")
    workspace.window!.endSheet(alert.window)
    try await until("queued sheet request") { workspace.activePane.currentDirectory == other && !workspace.activePane.isLoading }

    let resolved = try await Task.detached { try ExternalFolderRequest.resolve([folder, raw, hidden, raw, other], reveal: false) }.value
    try check(resolved.count == 2 && resolved[0].selection == [raw, hidden], "Requests group selections by folder and remove duplicates")
    let ignored = try ExternalFolderRequest.resolve([URL(string: "https://example.com/")!], reveal: false)
    try check(ignored.isEmpty, "Unrelated URL schemes do not open files or websites")
    workspace.selectTab(originalTab)
    for tab in workspace.tabs where tab !== originalTab { workspace.closeTab(tab) }
    source.navigate(fm.homeDirectoryForCurrentUser)
    try await until("external smoke cleanup") { !source.isLoading }
    print("FILE BROWSER INTEGRATION PASSED: launch queue, open/reveal payloads, selections, tabs, and sheet queue")
}
