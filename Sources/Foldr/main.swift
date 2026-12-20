import AppKit
import FoldrCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    var browser: BrowserWindowController?
    let fileBrowserIntegration = FileBrowserIntegration()
    func applicationWillFinishLaunching(_ notification: Notification) { fileBrowserIntegration.install() }
    func application(_ application: NSApplication, open urls: [URL]) { fileBrowserIntegration.open(urls) }
    private var captured = false
    private func argument(_ name: String) -> String? {
        guard let i = CommandLine.arguments.firstIndex(of: name), CommandLine.arguments.indices.contains(i+1) else { return nil }
        return CommandLine.arguments[i+1]
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        if let iconPath = argument("--icon-output") {
            makeAppIcon().tiffRepresentation.flatMap { NSBitmapImageRep(data: $0)?.representation(using: .png, properties: [:]) }.map { try? $0.write(to: URL(fileURLWithPath: iconPath)) }
            NSApp.terminate(nil); return
        }
        let screenshotPath = argument("--screenshot")
        let terminalFollowOnly = CommandLine.arguments.contains("--terminal-follow-smoke-test")
        let dragDropOnly = CommandLine.arguments.contains("--drag-drop-smoke-test")
        let previewPerformanceOnly = CommandLine.arguments.contains("--preview-performance-test")
        let thumbnailSmokeOnly = CommandLine.arguments.contains("--thumbnail-smoke-test")
        let workspaceSmokeOnly = CommandLine.arguments.contains("--workspace-smoke-test")
        let fileBrowserSmokeOnly = CommandLine.arguments.contains("--file-browser-smoke-test")
        let placesSmokeOnly = CommandLine.arguments.contains("--places-smoke-test")
        let documentsSmokeOnly = CommandLine.arguments.contains("--document-preview-smoke-test")
        let folderPreviewOnly = CommandLine.arguments.contains("--folder-preview-smoke-test")
        let photoSelectionOnly = CommandLine.arguments.contains("--photo-selection-smoke-test")
        let transferProgressOnly = CommandLine.arguments.contains("--transfer-progress-smoke-test")
        let copyConflictsOnly = CommandLine.arguments.contains("--copy-conflicts-smoke-test")
        let smokeTest = CommandLine.arguments.contains("--smoke-test") || workspaceSmokeOnly || terminalFollowOnly || dragDropOnly || previewPerformanceOnly || thumbnailSmokeOnly || fileBrowserSmokeOnly || placesSmokeOnly || documentsSmokeOnly || folderPreviewOnly || photoSelectionOnly || transferProgressOnly || copyConflictsOnly
        let documentationRoot = argument("--demo-root").map { URL(fileURLWithPath: $0, isDirectory: true).standardizedFileURL }
        if documentationRoot != nil && (screenshotPath == nil || argument("--path") == nil) {
            fputs("--demo-root requires --screenshot and an explicit --path inside the demo folder.\n", stderr); exit(1)
        }
        if let raw = argument("--theme"), let theme = AppTheme(rawValue: raw) { AppearanceSettings.shared.setTheme(theme, persist: false) }
        if let raw = argument("--crt"), let amount = Double(raw) { AppearanceSettings.shared.setCRT(amount, persist: false) }
        let requested = argument("--path") ?? (fileBrowserIntegration.receivedRequest ? nil : UserDefaults.standard.string(forKey: "lastDirectory"))
        let home = FileManager.default.homeDirectoryForCurrentUser
        let url = requested.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) } ?? home
        if let documentationRoot {
            let root = documentationRoot.resolvingSymlinksInPath().path, target = url.resolvingSymlinksInPath().path
            guard target == root || target.hasPrefix(root + "/") else {
                fputs("Documentation screenshots must browse inside --demo-root.\n", stderr); exit(1)
            }
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: target, isDirectory: &isDirectory), isDirectory.boolValue else {
                fputs("The documentation demo folder does not exist.\n", stderr); exit(1)
            }
        }
        // Do not synchronously stat a remembered network folder before showing the window.
        let workspace = BrowserWindowController(startingAt: previewPerformanceOnly || thumbnailSmokeOnly ? URL(fileURLWithPath: "/", isDirectory: true) : url, documentationRoot: documentationRoot, placesStore: smokeTest ? PlacesStore(preferences: nil) : nil); browser = workspace
        let controller = workspace.activePane!
        workspace.suppressAlerts = screenshotPath != nil || smokeTest
        if documentationRoot != nil { controller.window?.level = .floating }
        NSApp.applicationIconImage = makeAppIcon()
        buildMenus(workspace)
        fileBrowserIntegration.attach(to: workspace)
        workspace.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        controller.window?.makeKeyAndOrderFront(nil)
        controller.focusFiles()
        if CommandLine.arguments.contains("--window-info"), let window = controller.window {
            print("Window \(window.windowNumber), frame \(window.frame), minimum \(window.minSize), content minimum \(window.contentMinSize), fitting \(window.contentView!.fittingSize)")
            fflush(stdout)
        }
        if CommandLine.arguments.contains("--tiles") { controller.setGrid(true, persist: false) }
        if CommandLine.arguments.contains("--photos") { controller.setViewMode(.photos, persist: false) }
        if CommandLine.arguments.contains("--list") { controller.setViewMode(.list, persist: false) }
        if let raw = argument("--inspector-width"), let width = Double(raw) { controller.inspectorSplit.setInspectorWidth(width, persist: false) }
        if smokeTest {
            Task {
                do {
                    if copyConflictsOnly {
                        try await runCopyConflictSmokeTest(workspace)
                        workspace.shutdown(); NSApp.terminate(nil); return
                    }
                    if transferProgressOnly {
                        try await runTransferProgressSmokeTest(workspace)
                        workspace.shutdown(); NSApp.terminate(nil); return
                    }
                    if photoSelectionOnly {
                        try await runPhotoSelectionSmokeTest(controller)
                        workspace.shutdown(); NSApp.terminate(nil); return
                    }
                    if folderPreviewOnly {
                        try await runFolderPreviewSmokeTest(controller)
                        try await runDocumentPreviewSmokeTest(controller)
                        try await runInspectorSmokeTest(controller)
                        workspace.shutdown(); NSApp.terminate(nil); return
                    }
                    if documentsSmokeOnly {
                        try await runDocumentPreviewSmokeTest(controller)
                        try await runInspectorSmokeTest(controller)
                        workspace.shutdown(); NSApp.terminate(nil); return
                    }
                    if placesSmokeOnly {
                        try await runPlacesSmokeTest(workspace)
                        workspace.shutdown(); NSApp.terminate(nil); return
                    }
                    if fileBrowserSmokeOnly {
                        try await runFileBrowserIntegrationSmokeTest(workspace, integration: fileBrowserIntegration)
                        NSApp.terminate(nil); return
                    }
                    if thumbnailSmokeOnly {
                        if let path = argument("--orientation-file") {
                            try await runCameraOrientationSmokeTest(URL(fileURLWithPath: path))
                        }
                        try await runThumbnailSmokeTest(browser: controller)
                        workspace.shutdown(); NSApp.terminate(nil); return
                    }
                    if previewPerformanceOnly {
                        try await runPreviewPerformanceTest(controller, directory: url, childName: argument("--performance-child") ?? "Riverton Trip")
                        workspace.shutdown(); NSApp.terminate(nil); return
                    }
                    if dragDropOnly {
                        try await runDragDropSmokeTest(workspace)
                        NSApp.terminate(nil); return
                    }
                    if !terminalFollowOnly {
                        if !workspaceSmokeOnly {
                            try await runPlacesSmokeTest(workspace)
                            try await runSmokeTest(controller)
                            try await runTransferProgressSmokeTest(workspace)
                            try await runCopyConflictSmokeTest(workspace)
                        }
                        try await runWorkspaceSmokeTest(workspace)
                        try await runDragDropSmokeTest(workspace)
                        try await runFileBrowserIntegrationSmokeTest(workspace, integration: fileBrowserIntegration)
                    }
                    try await runTerminalFollowSmokeTest(workspace)
                    NSApp.terminate(nil)
                }
                catch { fputs("UI SMOKE FAILED: \(error)\n", stderr); exit(1) }
            }
        }
        if let screenshotPath {
            controller.onListingReady = { [weak self, weak controller] in
                guard let self, let controller, !self.captured else { return }
                self.captured = true
                if let row = controller.entries.firstIndex(where: { $0.kind == "Image" }) {
                    controller.table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
                }
                if CommandLine.arguments.contains("--split") {
                    workspace.newPane()
                    workspace.activePane.setViewMode(.tiles, persist: false)
                    workspace.activate(controller)
                }
                if CommandLine.arguments.contains("--extra-tab") { workspace.newTab(); workspace.selectTab(workspace.tabs[0]) }
                if CommandLine.arguments.contains("--terminal") { controller.toggleTerminal() }
                if let raw = self.argument("--terminal-height"), let height = Double(raw) { controller.terminalSplit.setTerminalHeight(height, persist: false) }
                if CommandLine.arguments.contains("--theme-picker") { workspace.showAppearance() }
                if documentationRoot != nil {
                    controller.sidebar.outline.expandItem(controller.sidebar.outline.item(atRow: 0))
                    // A clean shell, with only a fixed read-only command in the staged folder.
                    if CommandLine.arguments.contains("--terminal") {
                        controller.terminalPane.terminal?.send(txt: "PS1='demo %% '; clear; pwd; ls -1\r")
                    }
                }
                if CommandLine.arguments.contains("--cleanup-dialog") { controller.showRawCleanup() }
                DispatchQueue.main.asyncAfter(deadline: .now()+1) {
                    guard let view = controller.window?.contentView else { NSApp.terminate(nil); return }
                    controller.window?.setContentSize(NSSize(width: 1240, height: 760))
                    controller.window?.center()
                    view.layoutSubtreeIfNeeded(); view.displayIfNeeded()
                    print("Capture geometry: window=\(controller.window!.frame.size), content=\(view.bounds.size)")
                    if CommandLine.arguments.contains("--dump-layout") {
                        func dump(_ node: NSView, _ depth: Int = 0) {
                            print(String(repeating: " ", count: depth) + "\(type(of: node)) \(node.frame) hidden=\(node.isHidden) ambiguous=\(node.hasAmbiguousLayout)")
                            for child in node.subviews { dump(child, depth + 1) }
                        }
                        dump(view)
                    }
                    // Let the window server commit the resize before capturing its pixels.
                    DispatchQueue.main.asyncAfter(deadline: .now()+0.25) {
                        // Capture only our window, never the desktop or another app.
                        let capture = Process()
                        capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                        capture.arguments = ["-x", "-o", "-l", String((controller.rawCleanupController?.window ?? controller.window!).windowNumber), screenshotPath]
                        do {
                            try capture.run(); capture.waitUntilExit()
                            guard capture.terminationStatus == 0 else { fputs("Window capture failed\n", stderr); exit(1) }
                            print("Screenshot saved: \(screenshotPath)")
                            print("Rendered \(controller.entries.count) items at \(controller.currentDirectory.path)")
                            controller.rawCleanupController?.closeSheet()
                        } catch { fputs("Screenshot failed: \(error)\n", stderr); exit(1) }
                        NSApp.terminate(nil)
                    }
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now()+20) { if !self.captured { fputs("Screenshot timed out\n", stderr); exit(1) } }
        }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        browser?.confirmTerminalClose() == false ? .terminateCancel : .terminateNow
    }
    func applicationWillTerminate(_ notification: Notification) { browser?.shutdown() }
    private func buildMenus(_ workspace: BrowserWindowController) {
        let browser = workspace.activePane!
        let main = NSMenu()
        func submenu(_ title: String) -> NSMenu {
            let item = NSMenuItem(); item.title = title
            let sub = NSMenu(title: title); item.submenu = sub; main.addItem(item); return sub
        }
        func item(_ menu: NSMenu, _ title: String, _ action: Selector, _ key: String = "", _ modifiers: NSEvent.ModifierFlags = .command, target: AnyObject? = nil) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = modifiers; item.target = target; menu.addItem(item)
        }
        let app = submenu("Foldr")
        item(app, "About Foldr", #selector(showAbout), target: self)
        item(app, "Appearance…", #selector(browser.showAppearance), ",", target: browser)
        item(app, "Default File Browser…", #selector(showDefaultFileBrowser), target: self)
        app.addItem(.separator())
        item(app, "Hide Foldr", #selector(NSApplication.hide(_:)), "h")
        item(app, "Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option])
        item(app, "Show All", #selector(NSApplication.unhideAllApplications(_:)))
        app.addItem(.separator()); item(app, "Quit Foldr", #selector(NSApplication.terminate(_:)), "q")
        let file = submenu("File")
        item(file, "New Tab", #selector(workspace.newTab), "t", target: workspace)
        item(file, "New Pane", #selector(workspace.newPane), "l", .control, target: workspace)
        file.addItem(.separator())
        item(file, "New Folder…", #selector(browser.newFolder), "n", [.command, .shift], target: browser)
        item(file, "New Folder with Selection…", #selector(browser.groupSelected), "g", [.command, .shift], target: browser)
        item(file, "Remove All RAWs…", #selector(browser.showRawCleanup), target: browser)
        item(file, "Open", #selector(browser.openSelected), "o", target: browser)
        item(file, "Quick Look", #selector(browser.toggleQuickLook), "y", target: browser)
        item(file, "Rename…", #selector(browser.renameFile), target: browser)
        file.addItem(.separator())
        item(file, "Move to Trash…", #selector(browser.trashFiles), "\u{8}", target: browser)
        item(file, "Close Tab", #selector(workspace.closeCurrentTab), "w", target: workspace)
        item(file, "Close Pane", #selector(workspace.closeCurrentPane), "w", [.control, .shift], target: workspace)
        item(file, "Close Window", #selector(NSWindow.performClose(_:)), "w", [.command, .shift])
        let edit = submenu("Edit")
        item(edit, "Undo", Selector(("undo:")), "z")
        item(edit, "Redo", Selector(("redo:")), "z", [.command, .shift])
        edit.addItem(.separator())
        item(edit, "Cut Text", #selector(NSText.cut(_:)), "x")
        item(edit, "Copy", #selector(browser.copy(_:)), "c")
        item(edit, "Paste", #selector(browser.paste(_:)), "v")
        item(edit, "Move Copied Items Here", #selector(browser.moveHere), "v", [.command, .option], target: browser)
        item(edit, "Copy Full Path", #selector(browser.copyPath), "c", [.command, .shift], target: browser)
        edit.addItem(.separator()); item(edit, "Select All", #selector(browser.selectAll(_:)), "a")
        let view = submenu("View")
        item(view, "List", #selector(browser.showList), "1", [.command, .option], target: browser)
        item(view, "Image Tiles", #selector(browser.showTiles), "2", [.command, .option], target: browser)
        item(view, "Photos (Group RAW Companions)", #selector(browser.showPhotos), "3", [.command, .option], target: browser)
        item(view, "Show Terminal", #selector(browser.toggleTerminal), "`", .control, target: browser)
        view.addItem(.separator())
        item(view, "Show Hidden Files", #selector(browser.toggleHidden), ".", [.command, .shift], target: browser)
        item(view, "Show Inspector", #selector(browser.toggleInspector), "i", [.command, .option], target: browser)
        item(view, "Refresh", #selector(browser.refresh), "r", target: browser)
        item(view, "Filter This Folder", #selector(browser.focusFilter), "f", target: browser)
        let go = submenu("Go")
        item(go, "Add Current Folder to Places", #selector(browser.addCurrentFolderToPlaces), target: browser)
        item(go, "Add Folders to Places…", #selector(Sidebar.choosePlaces), target: workspace.sidebar)
        go.addItem(.separator())
        item(go, "Connect to Server…", #selector(browser.connectToServer), "k", target: browser)
        go.addItem(.separator())
        item(go, "Back", #selector(browser.goBack), "[", target: browser)
        item(go, "Forward", #selector(browser.goForward), "]", target: browser)
        item(go, "Enclosing Folder", #selector(browser.goUp), String(UnicodeScalar(NSUpArrowFunctionKey)!), target: browser)
        item(go, "Go to Path", #selector(browser.focusPath), "l", target: browser)
        let window = submenu("Window")
        item(window, "Minimize", #selector(NSWindow.performMiniaturize(_:)), "m")
        item(window, "Zoom", #selector(NSWindow.performZoom(_:)))
        window.addItem(.separator())
        item(window, "Next Tab", #selector(workspace.nextTab), "]", [.command, .shift], target: workspace)
        item(window, "Previous Tab", #selector(workspace.previousTab), "[", [.command, .shift], target: workspace)
        let tabItem = NSMenuItem(title: "Go to Tab", action: nil, keyEquivalent: "")
        let tabMenu = NSMenu(title: "Go to Tab"); tabItem.submenu = tabMenu; window.addItem(tabItem)
        for number in 1...9 {
            item(tabMenu, "Tab \(number)", #selector(workspace.selectNumberedTab(_:)), String(number), target: workspace)
            tabMenu.items.last?.tag = number
        }
        NSApp.windowsMenu = window
        NSApp.mainMenu = main
    }
    @objc private func showDefaultFileBrowser() {
        if let browser { DefaultFileBrowser.show(in: browser) }
    }
    @objc private func showAbout() {
        NSApp.orderFrontStandardAboutPanel(options: [ .applicationName: "Foldr", .applicationVersion: "0.5.22", .version: "34", .credits: NSAttributedString(string: "A familiar place for your files.\nBuilt for the Mac. Inspired by the Macintosh.", attributes: [.font: Retro.font()]) ])
    }
}

MainActor.assumeIsolated {
    let app = NavigationApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.regular)
    withExtendedLifetime(delegate) { app.run() }
}
