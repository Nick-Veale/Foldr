import AppKit
import Quartz
import FoldrCore

@MainActor
final class BrowserWindowController: NSWindowController, NSWindowDelegate, NSPopoverDelegate, NSMenuItemValidation {
    let documentationRoot: URL?
    let sidebar: Sidebar
    let inspector = PreviewPane()
    private(set) var inspectorSplit: InspectorSplitView!
    let crtOverlay = CRTOverlay(frame: .zero)
    let appearanceController = AppearanceViewController()
    private let appearancePopover = NSPopover()
    private var appearanceObserver: NSObjectProtocol?
    private var appliedTheme: AppTheme?
    private(set) var buttons: [String: RetroButton] = [:]
    private(set) var tabs: [WorkspaceTab] = []
    private(set) var activeTab: WorkspaceTab!
    var activePane: BrowserPaneController! { activeTab?.activePane }
    var allPanes: [BrowserPaneController] { tabs.flatMap(\.panes) }
    var fileTransfers: [FileTransferSession] = []
    lazy var copyConflicts = CopyConflictPresenter(window: window!)
    func transferChanges(in directory: URL) -> [FileTransferChange] { fileTransfers.flatMap { $0.overlay(in: directory) } }
    func isTransferring(in directory: URL) -> Bool { fileTransfers.contains { $0.directories.contains(directory.path) } }
    lazy var dragNavigation = DragNavigationController(workspace: self)
    var suppressAlerts = false { didSet { allPanes.forEach { $0.suppressAlerts = suppressAlerts } } }
    private let tabContainer = Surface(role: .paper)
    private let tabStack = NSStackView()
    private let tabScroll = NSScrollView()
    private let searchHost = NSView()
    private var tabButtons: [UUID: WorkspaceTabButton] = [:]

    init(startingAt url: URL, documentationRoot: URL? = nil, placesStore: PlacesStore? = nil) {
        self.documentationRoot = documentationRoot; sidebar = Sidebar(documentationRoot: documentationRoot, placesStore: placesStore)
        let window = NavigationWindow(contentRect: NSRect(x: 0, y: 0, width: 1240, height: 760), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = "Foldr"; window.titleVisibility = .hidden; window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = false; window.minSize = NSSize(width: 1060, height: 640)
        window.backgroundColor = Retro.paper; window.isReleasedWhenClosed = false
        super.init(window: window); window.delegate = self
        buildInterface()
        window.onBack = { [weak self] in self?.navigate(.back) }
        window.onForward = { [weak self] in self?.navigate(.forward) }
        window.onNewTab = { [weak self] in self?.newTab() }
        window.onNewPane = { [weak self] in self?.newPane() }
        window.onSelectTab = { [weak self] number in self?.selectTab(number: number) }
        window.onMouseFocus = { [weak self] point in self?.activatePane(at: point) }
        window.onResponderFocus = { [weak self] view in self?.activatePane(containing: view) }
        appearancePopover.contentViewController = appearanceController
        appearancePopover.behavior = .transient; appearancePopover.delegate = self
        appearanceObserver = NotificationCenter.default.addObserver(forName: AppearanceSettings.changed, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.applyAppearance() } }
        window.contentView?.layoutSubtreeIfNeeded()
        addTab(startingAt: url, copying: nil)
        applyAppearance(); window.setContentSize(NSSize(width: 1240, height: 760)); window.center()
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { if let appearanceObserver { NotificationCenter.default.removeObserver(appearanceObserver) } }

    private func buildInterface() {
        guard let window else { return }
        let root = Surface(role: .paper); root.frame = NSRect(x: 0, y: 0, width: 1240, height: 760); window.contentView = root
        let vertical = NSStackView(); vertical.orientation = .vertical; vertical.spacing = 0; vertical.alignment = .leading
        root.addSubview(vertical); vertical.frame = root.bounds; vertical.autoresizingMask = [.width, .height]
        let titlebar = TitleStripe(role: .titleBackground)
        let title = Retro.label("Foldr", size: 14, bold: true, color: .titleText)
        let appIcon = NSImageView(image: makeAppIcon(size: 16))
        appIcon.setAccessibilityElement(false)
        let titleGroup = NSStackView(views: [appIcon, title]); titleGroup.orientation = .horizontal; titleGroup.spacing = 8
        titleGroup.alignment = .centerY
        titlebar.addSubview(titleGroup); titleGroup.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            appIcon.widthAnchor.constraint(equalToConstant: 16), appIcon.heightAnchor.constraint(equalToConstant: 16),
            titleGroup.centerXAnchor.constraint(equalTo: titlebar.centerXAnchor), titleGroup.centerYAnchor.constraint(equalTo: titlebar.centerYAnchor)
        ])
        let height = window.frame.height - window.contentLayoutRect.height
        vertical.addArrangedSubview(titlebar); titlebar.heightAnchor.constraint(equalToConstant: height > 0 ? height : 32).isActive = true
        let toolbar = Surface()
        let tools = NSStackView(); tools.orientation = .horizontal; tools.spacing = 7
        toolbar.addSubview(tools); tools.translatesAutoresizingMaskIntoConstraints = false
        func button(_ key: String, _ title: String, _ icon: PixelIcon, _ action: Selector, _ tip: String) {
            let b: RetroButton
            if ["back", "forward", "up"].contains(key) {
                let navigation = NavigationDropButton(title, icon: icon, target: nil, action: action)
                navigation.enableDragNavigation(workspace: self, direction: key == "forward" ? .forward : .back)
                b = navigation
            } else { b = RetroButton(title, icon: icon, target: nil, action: action) }
            b.toolTip = tip; b.setAccessibilityLabel(tip)
            if ["terminal", "inspector", "theme"].contains(key) { b.setButtonType(.pushOnPushOff) }
            tools.addArrangedSubview(b); buttons[key] = b
        }
        button("back", "", .back, #selector(BrowserPaneController.goBack), "Back to parent folder (⌘[); hold a dragged item here to go back")
        button("forward", "", .forward, #selector(BrowserPaneController.goForward), "Forward (⌘]); hold a dragged item here to go forward")
        button("up", "", .up, #selector(BrowserPaneController.goUp), "Enclosing folder (⌘↑); hold a dragged item here to go up")
        let sep = Retro.divider(); tools.addArrangedSubview(sep); sep.widthAnchor.constraint(equalToConstant: 1).isActive = true; sep.heightAnchor.constraint(equalToConstant: 22).isActive = true
        button("new", "New folder", .newFolder, #selector(BrowserPaneController.newFolder), "New folder (⇧⌘N)")
        button("copy", "Copy", .copy, #selector(BrowserPaneController.copy(_:)), "Copy (⌘C)")
        button("paste", "Paste", .paste, #selector(BrowserPaneController.paste(_:)), "Paste (⌘V); move copied files with ⌥⌘V")
        button("rename", "Rename", .rename, #selector(BrowserPaneController.renameFile), "Rename (Return)")
        button("trash", "", .trash, #selector(BrowserPaneController.trashFiles), "Move to Trash (⌘⌫)")
        let spacer = NSView(); tools.addArrangedSubview(spacer); spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        tools.addArrangedSubview(searchHost)
        NSLayoutConstraint.activate([searchHost.widthAnchor.constraint(equalToConstant: 180), searchHost.heightAnchor.constraint(equalToConstant: 28)])
        button("terminal", "", .terminal, #selector(BrowserPaneController.toggleTerminal), "Show or hide terminal (⌃`)")
        button("inspector", "", .eye, #selector(BrowserPaneController.toggleInspector), "Show or hide inspector (⌥⌘I)")
        button("theme", "Theme", .palette, #selector(showAppearance), "Choose a theme and adjust CRT intensity (⌘,)")
        NSLayoutConstraint.activate([tools.leadingAnchor.constraint(equalTo: toolbar.leadingAnchor, constant: 16), tools.trailingAnchor.constraint(equalTo: toolbar.trailingAnchor, constant: -16), tools.centerYAnchor.constraint(equalTo: toolbar.centerYAnchor)])
        vertical.addArrangedSubview(toolbar); toolbar.heightAnchor.constraint(equalToConstant: 56).isActive = true
        let tabBar = Surface()
        tabScroll.documentView = tabStack; tabScroll.hasHorizontalScroller = true; tabScroll.autohidesScrollers = true
        tabScroll.drawsBackground = false; tabScroll.borderType = .noBorder
        tabStack.orientation = .horizontal; tabStack.spacing = 6
        tabStack.translatesAutoresizingMaskIntoConstraints = false
        let add = RetroButton("+", target: self, action: #selector(newTab)); add.toolTip = "New tab (⌘T)"; add.setAccessibilityLabel("New tab")
        let split = RetroButton("Split pane", target: self, action: #selector(newPane)); split.toolTip = "New pane in this folder (⌃L)"
        for view in [tabScroll, add, split] { tabBar.addSubview(view); view.translatesAutoresizingMaskIntoConstraints = false }
        NSLayoutConstraint.activate([
            tabScroll.leadingAnchor.constraint(equalTo: tabBar.leadingAnchor, constant: 16), tabScroll.trailingAnchor.constraint(equalTo: add.leadingAnchor, constant: -8), tabScroll.centerYAnchor.constraint(equalTo: tabBar.centerYAnchor), tabScroll.heightAnchor.constraint(equalToConstant: 32),
            tabStack.leadingAnchor.constraint(equalTo: tabScroll.contentView.leadingAnchor), tabStack.topAnchor.constraint(equalTo: tabScroll.contentView.topAnchor),
            add.widthAnchor.constraint(equalToConstant: 30), add.centerYAnchor.constraint(equalTo: tabBar.centerYAnchor), add.trailingAnchor.constraint(equalTo: split.leadingAnchor, constant: -7),
            split.trailingAnchor.constraint(equalTo: tabBar.trailingAnchor, constant: -16), split.centerYAnchor.constraint(equalTo: tabBar.centerYAnchor)])
        vertical.addArrangedSubview(tabBar); tabBar.heightAnchor.constraint(equalToConstant: 42).isActive = true
        let topLine = Surface(role: .ink); topLine.alphaValue = Retro.chromeLineOpacity
        vertical.addArrangedSubview(topLine); topLine.heightAnchor.constraint(equalToConstant: 1).isActive = true
        let body = NSStackView(); body.orientation = .horizontal; body.spacing = 0; body.alignment = .top
        sidebar.widthAnchor.constraint(equalToConstant: 210).isActive = true
        sidebar.onNavigate = { [weak self] in self?.activePane.navigate($0) }
        sidebar.onError = { [weak self] in self?.activePane.showError($0) }
        sidebar.onConnect = { [weak self] in self?.activePane.connectToServer() }
        inspector.onOpen = { [weak self] in self?.activePane.openSelected() }
        inspector.onRevealChild = { [weak self] url in
            guard let self, self.window?.attachedSheet == nil, !self.activePane.isPerformingOperation else { return }
            self.activePane.revealExternalSelection([url], in: url.deletingLastPathComponent())
        }
        let leftLine = Retro.divider(); leftLine.widthAnchor.constraint(equalToConstant: 1).isActive = true
        inspectorSplit = InspectorSplitView(browser: tabContainer, inspector: inspector)
        inspectorSplit.shouldPersist = { [weak self] in self?.suppressAlerts == false }
        for view in [sidebar, leftLine, inspectorSplit!] { body.addArrangedSubview(view); view.heightAnchor.constraint(equalTo: body.heightAnchor).isActive = true }
        inspectorSplit.widthAnchor.constraint(greaterThanOrEqualToConstant: InspectorSplitView.minimumBrowserWidth).isActive = true
        vertical.addArrangedSubview(body); body.setContentHuggingPriority(.init(1), for: .vertical)
        for view in vertical.arrangedSubviews { view.widthAnchor.constraint(equalTo: vertical.widthAnchor).isActive = true }
        root.addSubview(crtOverlay, positioned: .above, relativeTo: vertical)
        crtOverlay.frame = root.bounds; crtOverlay.autoresizingMask = [.width, .height]
    }

    private func addTab(startingAt url: URL, copying source: BrowserPaneController?, selecting selection: [URL] = []) {
        let pane = BrowserPaneController(workspace: self, startingAt: url, copying: source, selecting: selection)
        let tab = WorkspaceTab(pane: pane); tabs.append(tab)
        tabContainer.addSubview(tab.view); tab.view.frame = tabContainer.bounds; tab.view.autoresizingMask = [.width, .height]
        let button = WorkspaceTabButton(); tabButtons[tab.id] = button; tabStack.addArrangedSubview(button)
        button.onSelect = { [weak self, weak tab] in if let tab { self?.selectTab(tab) } }
        button.onClose = { [weak self, weak tab] in if let tab { self?.closeTab(tab) } }
        selectTab(tab)
    }
    @objc func newTab() {
        guard window?.attachedSheet == nil, let source = activePane else { return }
        addTab(startingAt: source.currentDirectory, copying: source)
    }
    func openExternally(_ request: ExternalFolderRequest, useInitialPane: Bool = false) {
        // Preserve unrelated tabs and terminal sessions. Reuse a loaded pane
        // only when it already shows the requested folder and is not busy.
        if useInitialPane {
            activePane.revealExternalSelection(request.selection, in: request.directory)
        } else if let tab = tabs.first(where: { tab in tab.panes.contains(where: {
            $0.currentDirectory == request.directory && !$0.isLoading && !$0.isPerformingOperation
        }) }), let pane = tab.panes.first(where: {
            $0.currentDirectory == request.directory && !$0.isLoading && !$0.isPerformingOperation
        }) {
            selectTab(tab); activate(pane)
            activePane.revealExternalSelection(request.selection, in: request.directory)
        } else {
            addTab(startingAt: request.directory, copying: activePane, selecting: request.selection)
        }
        window?.deminiaturize(nil); showWindow(nil); window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true); activePane.focusFiles()
    }
    @objc func newPane() {
        guard window?.attachedSheet == nil, let source = activePane else { return }
        let pane = BrowserPaneController(workspace: self, startingAt: source.currentDirectory, copying: source)
        activeTab.insert(pane, after: source); activate(pane); activeTab.revealActivePane(); pane.focusFiles()
    }
    func selectTab(_ tab: WorkspaceTab) {
        guard tabs.contains(where: { $0 === tab }), window?.attachedSheet == nil else { return }
        window?.makeFirstResponder(nil); activeTab = tab
        for candidate in tabs { candidate.view.isHidden = candidate !== tab }
        activate(tab.activePane); window?.contentView?.layoutSubtreeIfNeeded()
        for pane in allPanes { pane.grid.updateVisibility() }
        tab.activePane.focusFiles(); tab.revealActivePane()
        if let button = tabButtons[tab.id] { tabStack.scrollToVisible(button.frame) }
        dragNavigation.didSelectTab()
    }
    func activate(_ pane: BrowserPaneController) {
        guard let activeTab, activeTab.panes.contains(where: { $0 === pane }) else { return }
        activeTab.activePane = pane
        for (key, button) in buttons { button.target = key == "theme" ? self : pane }
        if pane.search.superview !== searchHost {
            searchHost.subviews.forEach { $0.removeFromSuperview() }
            searchHost.addSubview(pane.search); pane.search.frame = searchHost.bounds; pane.search.autoresizingMask = [.width, .height]
        }
        func retarget(_ menu: NSMenu) {
            for item in menu.items { if item.target is BrowserPaneController { item.target = pane }; if let sub = item.submenu { retarget(sub) } }
        }
        if let menu = NSApp.mainMenu { retarget(menu) }
        for p in activeTab.panes { p.setMultiplePanes(activeTab.panes.count > 1) }
        pane.becameActive(); paneDidNavigate(pane)
        if QLPreviewPanel.sharedPreviewPanelExists(), QLPreviewPanel.shared()?.isVisible == true { QLPreviewPanel.shared()?.orderOut(nil) }
    }
    private func activatePane(at point: NSPoint) {
        guard window?.attachedSheet == nil, let activeTab else { return }
        for pane in activeTab.panes where pane.view.visibleRect.contains(pane.view.convert(point, from: nil)) {
            if activePane !== pane { activate(pane) }; return
        }
    }
    private func activatePane(containing view: NSView) {
        guard let pane = activeTab?.panes.first(where: { view === $0.view || view.isDescendant(of: $0.view) }), activePane !== pane else { return }
        activate(pane)
    }
    func paneDidNavigate(_ pane: BrowserPaneController) {
        if pane.isActive { window?.title = "\(pane.currentDirectory.lastPathComponent) — Foldr"; sidebar.highlight(pane.currentDirectory) }
        for tab in tabs {
            let name = tab.activePane.currentDirectory.path == "/" ? "Macintosh HD" : tab.activePane.currentDirectory.lastPathComponent
            tabButtons[tab.id]?.update(title: name, path: tab.activePane.currentDirectory.path, selected: activeTab === tab)
        }
    }
    @objc func closeCurrentTab() { if let activeTab { closeTab(activeTab) } }
    @objc func closeCurrentPane() { if let activePane { closePane(activePane) } }
    func closePane(_ pane: BrowserPaneController) {
        guard window?.attachedSheet == nil, let tab = tabs.first(where: { $0.panes.contains(where: { $0 === pane }) }) else { return }
        if tab.panes.count == 1 { closeTab(tab); return }
        guard confirmClose([pane]) else { return }
        window?.makeFirstResponder(nil); pane.dispose(); tab.remove(pane)
        if tab === activeTab { activate(tab.activePane); tab.activePane.focusFiles() }
    }
    func closeTab(_ tab: WorkspaceTab) {
        guard window?.attachedSheet == nil, let index = tabs.firstIndex(where: { $0 === tab }) else { return }
        if tabs.count == 1 { window?.performClose(nil); return }
        guard confirmClose(tab.panes) else { return }
        window?.makeFirstResponder(nil); tab.panes.forEach { $0.dispose() }; tab.view.removeFromSuperview()
        if let button = tabButtons.removeValue(forKey: tab.id) { tabStack.removeArrangedSubview(button); button.removeFromSuperview() }
        tabs.remove(at: index)
        if activeTab === tab { selectTab(tabs[min(index, tabs.count - 1)]) } else { activePane.focusFiles() }
    }
    func selectTab(number: Int) {
        guard window?.attachedSheet == nil, (1...9).contains(number), tabs.indices.contains(number - 1) else { return }
        let tab = tabs[number - 1]
        guard tab !== activeTab else { return }
        selectTab(tab)
    }
    @objc func selectNumberedTab(_ sender: NSMenuItem) { selectTab(number: sender.tag) }
    @objc func nextTab() { cycleTab(1) }
    @objc func previousTab() { cycleTab(-1) }
    private func cycleTab(_ offset: Int) {
        guard let index = tabs.firstIndex(where: { $0 === activeTab }) else { return }
        selectTab(tabs[(index + offset + tabs.count) % tabs.count])
    }
    private func confirmClose(_ panes: [BrowserPaneController]) -> Bool {
        guard !panes.contains(where: \.isPerformingOperation) else { NSSound.beep(); return false }
        guard !suppressAlerts, panes.contains(where: { $0.terminalPane.hasForegroundJob }) else { return true }
        let alert = NSAlert(); alert.messageText = "Close with a command still running?"
        alert.informativeText = "Closing will end the terminal sessions in these panes."
        alert.addButton(withTitle: "Keep Open"); alert.addButton(withTitle: "Close")
        return alert.runModal() == .alertSecondButtonReturn
    }
    func confirmTerminalClose() -> Bool { confirmClose(allPanes) }
    func shutdown() { copyConflicts.cancelAll(closing: true); dragNavigation.end(); inspector.closePreview(); allPanes.forEach { $0.dispose() } }
    func windowShouldClose(_ sender: NSWindow) -> Bool { guard confirmTerminalClose() else { return false }; shutdown(); return true }
    @objc func copy(_ sender: Any?) { activePane.copy(sender) }
    @objc func paste(_ sender: Any?) { activePane.paste(sender) }
    override func selectAll(_ sender: Any?) { activePane.selectAll(sender) }
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(selectNumberedTab(_:)) {
            let index = item.tag - 1
            guard (1...9).contains(item.tag), tabs.indices.contains(index) else {
                item.title = "Tab \(item.tag)"; item.state = .off; return false
            }
            let tab = tabs[index], directory = tab.activePane.currentDirectory
            item.title = "Tab \(item.tag): \(directory.path == "/" ? "Macintosh HD" : directory.lastPathComponent)"
            item.state = tab === activeTab ? .on : .off
            return window?.attachedSheet == nil
        }
        if item.action == #selector(nextTab) || item.action == #selector(previousTab) { return tabs.count > 1 }
        if item.action == #selector(copy(_:)) || item.action == #selector(paste(_:)) { return activePane.validateMenuItem(item) }
        return window?.attachedSheet == nil
    }
    func updateToggleButtons() {
        buttons["terminal"]?.state = activePane?.terminalVisible == true ? .on : .off
        buttons["inspector"]?.state = inspector.isHidden ? .off : .on
        buttons["theme"]?.state = appearancePopover.isShown ? .on : .off
    }
    func applyAppearance() {
        let settings = AppearanceSettings.shared; crtOverlay.intensity = settings.crtIntensity
        guard appliedTheme != settings.theme, let window, let root = window.contentView else { return }
        appliedTheme = settings.theme; window.appearance = NSAppearance(named: settings.theme.isDark ? .darkAqua : .aqua)
        window.backgroundColor = Retro.paper; applyThemeRecursively(root)
        for pane in allPanes { pane.applyAppearance() }
        if appearancePopover.isShown { appearanceController.sync() }
    }
    @objc func showAppearance() {
        guard let button = buttons["theme"] else { return }
        if appearancePopover.isShown { appearancePopover.performClose(nil); return }
        _ = appearanceController.view; appearanceController.sync()
        appearancePopover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY); updateToggleButtons()
    }
    func popoverDidClose(_ notification: Notification) { updateToggleButtons() }
}
