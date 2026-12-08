import AppKit
import FoldrCore

@MainActor
func runWorkspaceSmokeTest(_ workspace: BrowserWindowController) async throws {
    func check(_ value: @autoclosure () -> Bool, _ message: String) throws {
        if !value() { throw SmokeFailure.failed(message) }
    }
    func until(_ message: String, _ condition: () -> Bool) async throws {
        let end = Date().addingTimeInterval(10)
        while !condition() {
            if Date() > end { throw SmokeFailure.failed("Timed out: \(message)") }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }
    func near(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) < 1 }
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("FoldrWorkspace-\(UUID().uuidString)")
    try fm.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: root) }
    let child = try FileSystem.createFolder(named: "Child", in: root)
    try Data("alpha".utf8).write(to: root.appendingPathComponent("alpha.txt"))
    try Data("beta".utf8).write(to: root.appendingPathComponent("beta.txt"))
    let first = workspace.activePane!, firstTab = workspace.activeTab!
    first.navigate(root); first.setViewMode(.list, persist: false)
    try await until("workspace fixture") { !first.isLoading && first.entries.count == 3 }
    first.table.selectRowIndexes([1], byExtendingSelection: false)
    let selected = first.selectedEntries
    let window = workspace.window as! NavigationWindow
    func shortcut(_ key: String, code: UInt16, modifiers: NSEvent.ModifierFlags) throws {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: code)!
        try check(window.performKeyEquivalent(with: event), "Workspace shortcut is handled")
    }
    try shortcut("l", code: 37, modifiers: .control)
    let second = workspace.activePane!
    try await until("second pane") { !second.isLoading && second.currentDirectory.path == root.path }
    try check(firstTab.panes.count == 2 && first !== second, "Control-L creates a pane in the current tab")
    try check(first.selectedEntries == selected && second.selectedEntries.isEmpty, "Panes have independent selections")
    try check(second.terminalPane.terminal == nil, "New pane starts without a shell")
    second.navigate(child)
    try await until("second pane navigates") { !second.isLoading && second.currentDirectory.path == child.path }
    try check(first.currentDirectory.path == root.path, "Navigating one pane leaves the other in place")
    first.navigate(root, refresh: true)
    try await until("inactive pane refresh") { !first.isLoading }
    try check(workspace.activePane === second && window.title.hasPrefix("Child"), "Background loads leave active pane and title alone")
    _ = window.makeFirstResponder(first.table)
    try check(workspace.activePane === first && workspace.buttons["new"]?.target === first, "Keyboard focus routes toolbar actions to its pane")
    let point = second.view.convert(NSPoint(x: 25, y: second.view.bounds.height - 20), to: nil)
    window.onMouseFocus?(point)
    try check(workspace.activePane === second, "Clicking a pane activates it before file actions")
    second.goBack()
    try await until("pane back") { !second.isLoading && second.currentDirectory.path == root.path }
    workspace.activate(first); first.toggleTerminal()
    guard let terminal = first.terminalPane.terminal else { throw SmokeFailure.failed("Missing workspace terminal") }
    func output() -> String { String(decoding: terminal.getTerminal().getBufferAsData(), as: UTF8.self) }
    try await until("workspace shell prompt") { output().contains("foldr-test") }
    try check(workspace.buttons["terminal"]?.state == .on && workspace.buttons["inspector"]?.state == .on, "Open drawers have pressed buttons")
    let pid = terminal.process.shellPid
    first.terminalSplit.setTerminalHeight(340, persist: false); window.contentView?.layoutSubtreeIfNeeded()
    let rows = terminal.getTerminal().rows
    first.terminalSplit.setTerminalHeight(180, persist: false); window.contentView?.layoutSubtreeIfNeeded()
    try await until("terminal receives resized grid") { terminal.getTerminal().rows < rows }
    try check(terminal.process.shellPid == pid, "Terminal resize keeps the same shell")
    terminal.send(txt: "sleep 30\r")
    try await until("workspace foreground job") { first.terminalPane.hasForegroundJob }
    try shortcut("t", code: 17, modifiers: .command)
    let third = workspace.activePane!, secondTab = workspace.activeTab!
    try await until("new tab listing") { !third.isLoading }
    try check(workspace.tabs.count == 2 && third.currentDirectory.path == root.path && secondTab.panes.count == 1, "Command-T from terminal creates an independent tab in the same folder")
    try check(firstTab.view.isHidden && !secondTab.view.isHidden, "Only the active tab is displayed")
    try check(first.terminalPane.hasForegroundJob && terminal.process.shellPid == pid, "Hidden tab keeps running shell alive")
    try check(workspace.buttons["terminal"]?.state == .off, "Terminal button follows active pane visibility")
    var reloads = 0; first.onListingReady = { reloads += 1 }
    workspace.selectTab(firstTab)
    try check(workspace.activePane === first && first.selectedEntries == selected && reloads == 0, "Switching tabs restores focus and selection without reloading")
    terminal.send(txt: "\u{3}")
    try await until("workspace interrupt") { !first.terminalPane.hasForegroundJob }
    second.goForward()
    try await until("independent forward history") { !second.isLoading && second.currentDirectory.path == child.path }
    try check(first.currentDirectory.path == root.path, "Forward history belongs to its pane")
    workspace.activate(first); workspace.buttons["terminal"]?.performClick(nil)
    try check(workspace.buttons["terminal"]?.state == .off, "Hidden terminal button is raised")
    workspace.buttons["inspector"]?.performClick(nil); try check(workspace.buttons["inspector"]?.state == .off, "Hidden inspector button is raised")
    workspace.buttons["inspector"]?.performClick(nil); try check(workspace.buttons["inspector"]?.state == .on, "Shown inspector button is pressed")
    workspace.buttons["theme"]?.performClick(nil); try check(workspace.buttons["theme"]?.state == .on, "Open theme popover button is pressed")
    workspace.buttons["theme"]?.performClick(nil)
    try await until("theme close updates button") { workspace.buttons["theme"]?.state == .off }
    workspace.selectTab(secondTab)
    for _ in 0..<3 { workspace.newPane() }
    window.contentView?.layoutSubtreeIfNeeded()
    try check(secondTab.panes.count == 4 && secondTab.panes.allSatisfy { $0.view.frame.width >= 319 }, "Extra panes scroll horizontally without becoming unusably narrow")
    if secondTab.split.bounds.width > secondTab.view.contentSize.width + 1 {
        try check(secondTab.view.contentView.bounds.origin.x > 0, "New pane scrolls into view")
    }
    try check(secondTab.activePane.view.visibleRect.width > 0, "New pane is visible at any window width")
    secondTab.split.scrollToVisible(secondTab.panes[0].view.frame)
    try check(near(secondTab.view.contentView.bounds.origin.x, 0), "Panes scroll back to the first folder")
    try check(secondTab.panes.allSatisfy { near($0.view.frame.height, secondTab.split.bounds.height) }, "Pane heights stay aligned")
    workspace.selectTab(firstTab); workspace.closeTab(secondTab)
    try check(workspace.tabs.count == 1 && workspace.activeTab === firstTab, "Closing a background tab preserves active tab")
    workspace.closePane(first)
    try check(first.terminalPane.terminal == nil && workspace.activePane === second && firstTab.panes.count == 1, "Closing pane shuts down its shell and focuses its neighbour")
    first.onListingReady = nil

    let domain = "FoldrTerminalTest-\(UUID().uuidString)"
    let preferences = UserDefaults(suiteName: domain)!
    defer { preferences.removePersistentDomain(forName: domain) }
    let split = TerminalSplitView(browser: NSView(), terminal: TerminalPane(), preferences: preferences)
    split.setFrameSize(NSSize(width: 600, height: 700)); split.setTerminalHidden(false); split.setTerminalHeight(400)
    try check(split.isFlipped && near(split.terminal.frame.height, 400) && split.terminal.frame.minY > split.browser.frame.minY, "Terminal sits beneath file area at chosen height")
    split.setFrameSize(NSSize(width: 600, height: 450))
    try check(near(split.browser.frame.height, 170) && near(split.preferredTerminalHeight, 400), "Small window clamps drawer without losing preferred height")
    split.setFrameSize(NSSize(width: 600, height: 700))
    try check(near(split.terminal.frame.height, 400), "Taller window restores terminal height")
    split.setTerminalHidden(true)
    try check(near(split.browser.frame.height, 700) && split.dividerThickness == 0, "Hidden terminal reclaims all space")
    split.setTerminalHidden(false)
    split.setPosition(0, ofDividerAt: 0)
    try check(split.browser.frame.height >= 170, "Native terminal divider preserves usable file area")
    split.setPosition(699, ofDividerAt: 0)
    try check(split.terminal.frame.height >= 140, "Native terminal divider preserves usable terminal")
    split.setTerminalHeight(350)
    let restored = TerminalSplitView(browser: NSView(), terminal: TerminalPane(), preferences: preferences)
    try check(near(restored.preferredTerminalHeight, 350), "Terminal height survives restart")
    let reset = NSEvent.mouseEvent(with: .leftMouseDown, location: split.convert(NSPoint(x: split.dividerRect.midX, y: split.dividerRect.midY), to: nil), modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 2, pressure: 1)!
    split.mouseDown(with: reset)
    try check(near(split.terminal.frame.height, TerminalSplitView.defaultHeight), "Double-click resets terminal divider")
    print("WORKSPACE CHECK PASSED: keyboard tabs/panes, independent navigation and selection, focused actions, no-reload tab switching, running shell preservation and cleanup, scrolling panes, toggle button states, native terminal resizing, minimum sizes, reset and saved height.")
}
