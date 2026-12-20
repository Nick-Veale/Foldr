import AppKit
import Quartz
import FoldrCore

@MainActor
final class BrowserPaneController: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate, NSSearchFieldDelegate, NSMenuItemValidation, @preconcurrency QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    let table = FileTable()
    weak var workspace: BrowserWindowController?
    var window: NSWindow? { workspace?.window }
    var sidebar: Sidebar { workspace!.sidebar }
    var inspector: PreviewPane { workspace!.inspector }
    var inspectorSplit: InspectorSplitView { workspace!.inspectorSplit }
    var crtOverlay: CRTOverlay { workspace!.crtOverlay }
    var appearanceController: AppearanceViewController { workspace!.appearanceController }
    var isActive: Bool { workspace?.activePane === self }
    var isPerformingOperation: Bool { operationInProgress }
    private(set) var terminalSplit: TerminalSplitView!
    private let closePaneButton = RetroButton("×", target: nil, action: #selector(closePane))
    let grid = ImageGrid(frame: .zero)
    let transferProgress = TransferProgressView()
    let terminalPane = TerminalPane()
    let fileDropSurface = PaneDropSurface(role: .paper)
    private var dragRecords: [String: (entry: FileEntry, directory: URL)] = [:]
    private let listScroll = NSScrollView()
    private var listButton: RetroButton!
    private var tilesButton: RetroButton!
    private var photosButton: RetroButton!
    private let photoToolbar = Surface(role: .panel)
    private var filesTop: NSLayoutConstraint!
    private var removeRawsButton: RetroButton!
    private(set) var rawCleanupController: RawCleanupController?
    private var listing = BrowserListing.make([], mode: .list)
    private(set) var viewMode: FileViewMode = .list
    var isGrid: Bool { viewMode != .list }
    private(set) var terminalVisible = false
    // These fields may be prepared before their pane joins a window.
    let pathField = RetroTextField(frame: NSRect(x: 0, y: 0, width: 600, height: 29))
    let search = RetroTextField(frame: NSRect(x: 0, y: 0, width: 180, height: 28))
    private var serverController: ConnectServerController?
    private let status = Retro.label("Opening…", size: 10, color: .muted)
    private let storage = Retro.label("", size: 10, color: .muted)
    private let folderTitle = Retro.label("", size: 20, bold: true)
    private let folderSubtitle = Retro.label("", size: 10, color: .muted)
    private let emptyLabel = Retro.label("", size: 12, color: .muted)
    private let reader = DirectoryReader()
    private let allowsHomeFallback: Bool
    private let watcher = DirectoryWatcher()
    private var navigation = FolderNavigation()
    private var pendingNavigation: FolderNavigation?
    private var intendedNavigation: FolderNavigation { pendingNavigation ?? navigation }
    private var allEntries: [FileEntry] = []
    private(set) var entries: [FileEntry] = []
    private(set) var currentDirectory = FileManager.default.homeDirectoryForCurrentUser
    private var generation = 0
    private var sortGeneration = 0
    private(set) var isLoading = false
    private var operationInProgress = false
    private var updatingListing = false
    private var deferredTransferRefresh: Set<String> = []
    private var showHidden = false
    private var sort: FileSort = .name
    private var ascending = true
    private var quickLookURLs: [URL] = []
    private var buttons: [String: RetroButton] { isActive ? workspace!.buttons : [:] }
    private var filterWork: DispatchWorkItem?
    var onListingReady: (() -> Void)?
    var suppressAlerts = false
    private let dateFormatter: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "dd MMM yyyy"; return f
    }()

    init(workspace: BrowserWindowController, startingAt url: URL, copying source: BrowserPaneController? = nil, selecting selection: [URL] = []) {
        self.workspace = workspace
        allowsHomeFallback = workspace.documentationRoot == nil
        super.init(nibName: nil, bundle: nil)
        suppressAlerts = workspace.suppressAlerts
        buildInterface()
        if let source {
            showHidden = source.showHidden; sort = source.sort; ascending = source.ascending
            table.sortDescriptors = source.table.sortDescriptors
            terminalSplit.setTerminalHeight(source.terminalSplit.preferredTerminalHeight, persist: false)
        }
        let savedMode = UserDefaults.standard.string(forKey: "fileViewMode").flatMap(FileViewMode.init(rawValue:))
        setViewMode(source?.viewMode ?? savedMode ?? (UserDefaults.standard.bool(forKey: "imageGrid") ? .tiles : .list), persist: false)
        applyAppearance(); revealExternalSelection(selection, in: url)
    }
    required init?(coder: NSCoder) { fatalError() }
    func dispose() {
        if workspace?.dragNavigation.drag?.source === self { workspace?.dragNavigation.end() }
        dragRecords.removeAll(); fileDropSurface.clearDrag()
        generation += 1; sortGeneration += 1; watcher.stop(); filterWork?.cancel()
        onListingReady = nil; terminalPane.shutdown(); grid.reload([], selection: [])
    }
    func setMultiplePanes(_ multiple: Bool) {
        closePaneButton.isHidden = !multiple; storage.isHidden = multiple
        (view as? PaneSurface)?.showsActiveBorder = multiple && isActive
    }
    func becameActive() {
        sidebar.showHidden = showHidden; sidebar.highlight(currentDirectory)
        inspector.suspendLoading(true)
        showSelectionInInspector(); inspector.suspendLoading(isLoading); updateButtons()
    }
    @objc private func closePane() { workspace?.closePane(self) }
    var selectedEntries: [FileEntry] { table.selectedRowIndexes.compactMap { entries.indices.contains($0) ? entries[$0] : nil } }

    private func buildInterface() {
        let root = PaneSurface(role: .paper); root.frame = NSRect(x: 0, y: 0, width: 700, height: 600); view = root
        let vertical = NSStackView(); vertical.orientation = .vertical; vertical.spacing = 0; vertical.alignment = .leading
        root.install(vertical)
        search.placeholderString = "Filter this folder"; search.font = Retro.font(11); search.delegate = self
        search.focusRingType = .none; search.setAccessibilityLabel("Filter this folder")
        let pathBar = Surface()
        let pathCaption = Retro.label("PATH", size: 9, bold: true, color: .muted)
        pathField.font = Retro.font(12); pathField.textColor = Retro.ink; pathField.backgroundColor = Retro.paper
        pathField.isBezeled = false; pathField.bezelStyle = .squareBezel; pathField.focusRingType = .none
        pathField.target = self; pathField.action = #selector(enteredPath); pathField.delegate = self
        pathField.cell?.usesSingleLineMode = true; pathField.lineBreakMode = .byTruncatingHead
        pathField.setAccessibilityLabel("Full folder path; press Return to navigate")
        let go = RetroButton("Go", target: self, action: #selector(enteredPath)); go.toolTip = "Go to path (Return)"
        let pathStack = NSStackView(views: [pathCaption, pathField, go]); pathStack.spacing = 10
        pathBar.addSubview(pathStack); pathStack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([pathStack.leadingAnchor.constraint(equalTo: pathBar.leadingAnchor, constant: 18), pathStack.trailingAnchor.constraint(equalTo: pathBar.trailingAnchor, constant: -16), pathStack.centerYAnchor.constraint(equalTo: pathBar.centerYAnchor), pathField.heightAnchor.constraint(equalToConstant: 29)])
        vertical.addArrangedSubview(pathBar); pathBar.heightAnchor.constraint(equalToConstant: 43).isActive = true
        let topLine = Surface(role: .ink); topLine.alphaValue = Retro.chromeLineOpacity
        vertical.addArrangedSubview(topLine); topLine.heightAnchor.constraint(equalToConstant: 1).isActive = true

        let center = fileDropSurface; center.pane = self
        terminalSplit = TerminalSplitView(browser: center, terminal: terminalPane)
        terminalSplit.shouldPersist = { [weak self] in self?.suppressAlerts == false }
        vertical.addArrangedSubview(terminalSplit)
        terminalSplit.setContentHuggingPriority(.init(1), for: .vertical)
        folderTitle.font = Retro.font(16, bold: true); folderTitle.lineBreakMode = .byTruncatingTail
        folderTitle.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let heading = NSStackView(views: [folderTitle, folderSubtitle]); heading.orientation = .vertical; heading.alignment = .leading; heading.spacing = 5
        center.addSubview(heading); heading.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([heading.leadingAnchor.constraint(equalTo: center.leadingAnchor, constant: 22), heading.topAnchor.constraint(equalTo: center.topAnchor, constant: 19)])
        listButton = RetroButton("List", icon: .list, target: self, action: #selector(showList))
        tilesButton = RetroButton("Tiles", icon: .tiles, target: self, action: #selector(showTiles))
        photosButton = RetroButton("Photos", icon: .photos, target: self, action: #selector(showPhotos))
        for button in [listButton!, tilesButton!, photosButton!] { button.setButtonType(.pushOnPushOff) }
        photosButton.toolTip = "One HIF or JPG preview per filename, with RAW companions grouped (⌘3)"
        listButton.toolTip = "List view (⌘1)"; tilesButton.toolTip = "Image tiles (⌘2)"
        let viewButtons = NSStackView(views: [listButton, tilesButton, photosButton]); viewButtons.spacing = 5
        center.addSubview(viewButtons); viewButtons.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([viewButtons.leadingAnchor.constraint(equalTo: center.leadingAnchor, constant: 16), viewButtons.topAnchor.constraint(equalTo: center.topAnchor, constant: 64), heading.trailingAnchor.constraint(lessThanOrEqualTo: center.trailingAnchor, constant: -48)])
        closePaneButton.target = self; closePaneButton.toolTip = "Close pane"
        closePaneButton.setAccessibilityLabel("Close pane"); closePaneButton.isHidden = true
        center.addSubview(closePaneButton); closePaneButton.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([closePaneButton.trailingAnchor.constraint(equalTo: center.trailingAnchor, constant: -12), closePaneButton.topAnchor.constraint(equalTo: center.topAnchor, constant: 16), closePaneButton.widthAnchor.constraint(equalToConstant: 28)])
        configureTable()
        // Empty scroll areas and the empty-folder label need the menu too.
        for surface in [grid.collection, grid, listScroll, fileDropSurface, emptyLabel] as [NSView] {
            surface.menu = table.menu?.copy() as? NSMenu
        }
        grid.collection.onOpen = table.onOpen; grid.collection.onRename = table.onRename
        grid.collection.onPreview = table.onPreview; grid.collection.onParent = table.onParent
        grid.onSelection = { [weak self] indexes in self?.table.selectRowIndexes(indexes, byExtendingSelection: false) }
        grid.onDragWriter = { [weak self] row in self?.fileDragWriter(for: row) }
        grid.onDragBegan = { [weak self] session in self?.beginFileDrag(session) }
        grid.onDragEnded = { [weak self] in self?.endFileDrag() }
        grid.isHidden = true; terminalPane.isHidden = true
        terminalPane.onClose = { [weak self] in self?.toggleTerminal() }
        let scroll = listScroll; scroll.documentView = table; scroll.hasVerticalScroller = true; scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true; scroll.backgroundColor = Retro.paper; scroll.borderType = .noBorder
        center.addSubview(scroll); scroll.translatesAutoresizingMaskIntoConstraints = false
        filesTop = scroll.topAnchor.constraint(equalTo: center.topAnchor, constant: 106)
        NSLayoutConstraint.activate([scroll.leadingAnchor.constraint(equalTo: center.leadingAnchor), scroll.trailingAnchor.constraint(equalTo: center.trailingAnchor), filesTop, scroll.bottomAnchor.constraint(equalTo: center.bottomAnchor)])
        center.addSubview(grid); grid.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([grid.leadingAnchor.constraint(equalTo: scroll.leadingAnchor), grid.trailingAnchor.constraint(equalTo: scroll.trailingAnchor), grid.topAnchor.constraint(equalTo: scroll.topAnchor), grid.bottomAnchor.constraint(equalTo: scroll.bottomAnchor)])
        removeRawsButton = RetroButton("Remove all RAWs…", icon: .trash, target: self, action: #selector(showRawCleanup))
        removeRawsButton.toolTip = "Copy a command to remove RAF files from this folder and all subfolders"
        let photoHint = Retro.label("HIF / JPG previews only", size: 10, color: .muted)
        photoHint.lineBreakMode = .byTruncatingTail; photoHint.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        photoHint.toolTip = "File actions affect the displayed preview file. RAW companions stay separate."
        let photoTools = NSStackView(views: [photoHint, NSView(), removeRawsButton]); photoTools.spacing = 8
        photoToolbar.addSubview(photoTools); photoTools.translatesAutoresizingMaskIntoConstraints = false
        center.addSubview(photoToolbar); photoToolbar.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([photoToolbar.leadingAnchor.constraint(equalTo: center.leadingAnchor), photoToolbar.trailingAnchor.constraint(equalTo: center.trailingAnchor), photoToolbar.topAnchor.constraint(equalTo: center.topAnchor, constant: 106), photoToolbar.heightAnchor.constraint(equalToConstant: 40), photoTools.leadingAnchor.constraint(equalTo: photoToolbar.leadingAnchor, constant: 16), photoTools.trailingAnchor.constraint(equalTo: photoToolbar.trailingAnchor, constant: -16), photoTools.centerYAnchor.constraint(equalTo: photoToolbar.centerYAnchor)])
        photoToolbar.isHidden = true
        emptyLabel.maximumNumberOfLines = 3; emptyLabel.lineBreakMode = .byWordWrapping; emptyLabel.alignment = .center
        center.addSubview(emptyLabel); emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([emptyLabel.centerXAnchor.constraint(equalTo: center.centerXAnchor), emptyLabel.centerYAnchor.constraint(equalTo: scroll.centerYAnchor), emptyLabel.widthAnchor.constraint(lessThanOrEqualTo: center.widthAnchor, constant: -40)])
        emptyLabel.isHidden = true
        vertical.addArrangedSubview(transferProgress)
        let bottomLine = Surface(role: .ink); vertical.addArrangedSubview(bottomLine); bottomLine.heightAnchor.constraint(equalToConstant: 1).isActive = true
        status.lineBreakMode = .byTruncatingTail; status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let footer = Surface(); let footerStack = NSStackView(views: [status, NSView(), storage]); footerStack.spacing = 10
        footer.addSubview(footerStack); footerStack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([footerStack.leadingAnchor.constraint(equalTo: footer.leadingAnchor, constant: 18), footerStack.trailingAnchor.constraint(equalTo: footer.trailingAnchor, constant: -18), footerStack.centerYAnchor.constraint(equalTo: footer.centerYAnchor)])
        vertical.addArrangedSubview(footer); footer.heightAnchor.constraint(equalToConstant: 32).isActive = true
        for view in vertical.arrangedSubviews { view.widthAnchor.constraint(equalTo: vertical.widthAnchor).isActive = true }
    }

    func applyAppearance() {
        applyThemeRecursively(view)
        table.backgroundColor = Retro.paper
        for field in [pathField, search] {
            field.isBezeled = false; field.drawsBackground = true
            field.font = field === pathField ? .monospacedSystemFont(ofSize: 12, weight: .regular) : Retro.font(11)
            field.backgroundColor = Retro.paper; field.textColor = Retro.ink
            field.wantsLayer = true; field.layer?.borderColor = Retro.line.cgColor; field.layer?.borderWidth = 1
            if let editor = field.currentEditor() as? NSTextView { editor.textColor = Retro.ink; editor.insertionPointColor = Retro.ink; editor.backgroundColor = Retro.paper }
        }
        search.placeholderAttributedString = NSAttributedString(string: "Filter this folder", attributes: [.foregroundColor: Retro.muted, .font: Retro.font(11)])
        let selected = selectedEntries.map(\.url)
        reloadTable(selecting: selected)
    }
    @objc func showAppearance() { workspace?.showAppearance() }
    @objc func connectToServer() { presentServerConnection(address: nil) }
    private func presentServerConnection(address: String?) {
        guard let window, window.attachedSheet == nil else { return }
        let controller = ConnectServerController()
        controller.onConnected = { [weak self] url in self?.sidebar.refreshVolumes(); self?.navigate(url) }
        serverController = controller
        controller.present(for: window, address: address)
    }

    private func configureTable() {
        for (id, title, width) in [("name", "NAME ↑", 275.0), ("kind", "KIND", 125.0), ("size", "SIZE", 90.0), ("modified", "MODIFIED", 130.0)] {
            let column = NSTableColumn(identifier: .init(id)); column.width = width; column.minWidth = id == "name" ? 160 : 75
            column.headerCell = RetroHeaderCell(textCell: title)
            column.sortDescriptorPrototype = NSSortDescriptor(key: id, ascending: true)
            column.resizingMask = id == "name" ? .autoresizingMask : .userResizingMask
            table.addTableColumn(column)
        }
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        table.rowHeight = 34; table.intercellSpacing = NSSize(width: 0, height: 0)
        table.backgroundColor = Retro.paper; table.usesAlternatingRowBackgroundColors = false
        table.allowsMultipleSelection = true; table.allowsEmptySelection = true; table.focusRingType = .none
        table.dataSource = self; table.delegate = self; table.target = self; table.doubleAction = #selector(openSelected)
        table.setDraggingSourceOperationMask(.move, forLocal: true)
        table.setDraggingSourceOperationMask(.copy, forLocal: false)
        table.headerView?.frame.size.height = 29
        table.setAccessibilityLabel("Files in current folder")
        table.onOpen = { [weak self] in self?.openSelected() }; table.onRename = { [weak self] in self?.renameFile() }
        table.onPreview = { [weak self] in self?.toggleQuickLook() }; table.onParent = { [weak self] in self?.goUp() }
        let menu = NSMenu()
        for (title, action) in [("Open", #selector(openSelected)), ("Quick Look", #selector(toggleQuickLook)), ("Show RAW companion in List", #selector(showRawCompanion)), ("Rename…", #selector(renameFile)), ("New Folder with Selection…", #selector(groupSelected)), ("Copy", #selector(copy(_:))), ("Paste", #selector(paste(_:))), ("Move copied items here", #selector(moveHere)), ("Copy full path", #selector(copyPath)), ("Move to Trash…", #selector(trashFiles))] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: ""); item.target = self; menu.addItem(item)
        }
        table.menu = menu
        let addPlace = NSMenuItem(title: "Add to Places", action: #selector(addSelectedFoldersToPlaces), keyEquivalent: "")
        addPlace.target = self; menu.insertItem(addPlace, at: 1)
        let createFolder = NSMenuItem(title: "New Folder…", action: #selector(newFolder), keyEquivalent: "")
        createFolder.target = self
        menu.insertItem(.separator(), at: 0); menu.insertItem(createFolder, at: 0)
    }

    @objc func addCurrentFolderToPlaces() {
        guard !isLoading else { return }
        sidebar.addPlaces([currentDirectory])
    }
    @objc func addSelectedFoldersToPlaces() {
        guard !operationInProgress, !isLoading, !selectedEntries.isEmpty, selectedEntries.allSatisfy(\.isBrowsable) else { return }
        sidebar.addPlaces(selectedEntries.map(\.url))
    }

    func revealExternalSelection(_ selection: [URL], in directory: URL) {
        if !selection.isEmpty {
            // A requested RAW or hidden file must remain visible even when the
            // current view groups companions or the pane has a filter.
            if viewMode == .photos { setViewMode(.list, persist: false) }
            if selection.contains(where: { $0.lastPathComponent.hasPrefix(".") }) { showHidden = true; sidebar.showHidden = true }
        }
        navigate(directory, selecting: selection)
    }

    func navigate(_ url: URL, newNavigation: FolderNavigation? = nil, refresh: Bool = false, selecting: [URL] = []) {
        let destination = url.standardizedFileURL
        var proposed = newNavigation ?? navigation
        if newNavigation == nil { proposed.visit(destination) }
        pendingNavigation = proposed
        generation += 1; sortGeneration += 1; let request = generation
        if !refresh {
            grid.suspendThumbnails(true)
            if isActive { inspector.suspendLoading(true) }
        }
        isLoading = true; updateButtons(); status.stringValue = "Reading \(destination.lastPathComponent.isEmpty ? "/" : destination.lastPathComponent)…"
        let selection = !selecting.isEmpty ? selecting : (refresh ? selectedEntries.map(\.url) : [])
        let hidden = showHidden
        Task {
            do {
                let fetched = try await reader.list(destination, showHidden: hidden)
                guard request == generation else { return }
                var result: BrowserListing
                var prepared = fetched
                while true {
                    let changes = workspace?.transferChanges(in: destination) ?? []
                    let revision = sortGeneration, sort = self.sort, ascending = self.ascending, mode = viewMode
                    let query = refresh ? search.stringValue : ""
                    let snapshot = await Task.detached(priority: .userInitiated) {
                        let source = changes.isEmpty ? fetched : FileTransferChange.applying(changes, to: fetched, in: destination, showHidden: hidden)
                        return (source, BrowserListing.make(source, mode: mode, sort: sort, ascending: ascending, filter: query))
                    }.value
                    prepared = snapshot.0; result = snapshot.1
                    guard request == generation else { return }
                    if revision == sortGeneration { break }
                }
                // Network shares can report attribute/access notifications while
                // photos are being read. An unchanged listing must not tear down
                // the grid, cancel its previews, or rearm its own watcher. Still
                // honor filtering/view changes made while the read was in flight.
                if refresh && destination == currentDirectory && prepared == allEntries && result.entries == entries && selecting.isEmpty {
                    isLoading = false; pendingNavigation = nil
                    grid.suspendThumbnails(false)
                    if isActive { inspector.suspendLoading(false) }
                    updateStatus(); updateButtons(); onListingReady?(); finishDeferredTransferRefresh(); return
                }
                currentDirectory = destination; terminalPane.setBrowserDirectory(destination); allEntries = prepared
                listing = result; entries = result.entries
                navigation = proposed; pendingNavigation = nil
                if !refresh { search.stringValue = "" }
                isLoading = false
                pathField.stringValue = destination.path; pathField.toolTip = destination.path
                folderTitle.stringValue = destination.path == "/" ? "Macintosh HD" : destination.lastPathComponent
                folderSubtitle.stringValue = destination.path == "/" ? "THE ROOT OF IT ALL" : "\(fetched.filter(\.isBrowsable).count) folders · \(fetched.filter { !$0.isBrowsable }.count) files"
                workspace?.paneDidNavigate(self)
                reloadTable(selecting: selection)
                grid.suspendThumbnails(false)
                if isActive { inspector.suspendLoading(false) }
                watcher.watch(destination) { [weak self] in
                    guard let self, !self.operationInProgress, !self.isLoading, self.workspace?.isTransferring(in: self.currentDirectory) != true else { return }
                    self.sidebar.invalidate(self.currentDirectory)
                    self.navigate(self.currentDirectory, refresh: true)
                }
                if isActive && !suppressAlerts { UserDefaults.standard.set(destination.path, forKey: "lastDirectory") }
                Task { [weak self] in
                    let free = await Task.detached(priority: .utility) {
                        let attrs = try? FileManager.default.attributesOfFileSystem(forPath: destination.path)
                        return (attrs?[.systemFreeSize] as? NSNumber)?.int64Value
                    }.value
                    guard let self, request == self.generation else { return }
                    self.storage.stringValue = free.map { "\(ByteCountFormatter.string(fromByteCount: $0, countStyle: .file)) available" } ?? ""
                }
                onListingReady?()
                finishDeferredTransferRefresh()
            } catch {
                guard request == generation else { return }
                isLoading = false; pendingNavigation = nil
                grid.suspendThumbnails(false)
                if isActive { inspector.suspendLoading(false) }
                pathField.stringValue = currentDirectory.path; updateStatus(); updateButtons(); showError(error)
                let home = FileManager.default.homeDirectoryForCurrentUser
                if allowsHomeFallback && navigation.current == nil && destination.path != home.path { navigate(home) }
            }
        }
    }
    private func reloadTable(selecting urls: [URL]) {
        grid.reload([], selection: [])
        table.reloadData()
        let set = Set(urls.map { listing.representativeByURL[$0.standardizedFileURL] ?? $0.standardizedFileURL })
        table.selectRowIndexes(IndexSet(entries.indices.filter { set.contains(entries[$0].url.standardizedFileURL) }), byExtendingSelection: false)
        grid.reload(entries, selection: table.selectedRowIndexes, photoGroups: listing.photoGroups, photos: viewMode == .photos)
        if let first = table.selectedRowIndexes.first { table.scrollRowToVisible(first) }
        updateListingSummary()
    }
    private func updateListingSummary() {
        emptyLabel.stringValue = search.stringValue.isEmpty ? (viewMode == .photos ? "No HIF or JPG photos here. Switch to List or Tiles to see all files." : "This folder is empty.") : "No matching files."
        folderSubtitle.stringValue = viewMode == .photos ? "One preview per filename" : "\(allEntries.filter(\.isBrowsable).count) folders · \(allEntries.filter { !$0.isBrowsable }.count) files"
        emptyLabel.isHidden = !entries.isEmpty
        showSelectionInInspector(); updateStatus(); updateButtons()
    }
    private func showSelectionInInspector() {
        guard isActive else { return }
        let group = selectedEntries.count == 1 ? listing.photoGroups[selectedEntries[0].url] : nil
        inspector.show(selectedEntries, photoGroup: viewMode == .photos ? group : nil, showHidden: showHidden)
    }
    private func updateStatus() {
        let count = selectedEntries.count
        if viewMode == .photos {
            let folders = entries.filter(\.isBrowsable).count
            status.stringValue = "\(entries.count - folders) photos · \(folders) folders · \(listing.hiddenRawCount) RAWs hidden" + (count > 0 ? " · \(count) selected" : "")
            return
        }
        status.stringValue = "\(entries.count) item\(entries.count == 1 ? "" : "s")" + (count > 0 ? " · \(count) selected" : "") + (showHidden ? " · hidden files shown" : "")
    }
    func updateButtons() {
        if isActive { workspace?.updateToggleButtons() }
        let ready = !isLoading && !operationInProgress
        search.isEnabled = !isLoading
        buttons["back"]?.isEnabled = intendedNavigation.canGoBack
        buttons["forward"]?.isEnabled = intendedNavigation.canGoForward
        buttons["up"]?.isEnabled = intendedNavigation.canGoBack
        buttons["copy"]?.isEnabled = !selectedEntries.isEmpty && ready
        buttons["rename"]?.isEnabled = selectedEntries.count == 1 && ready
        buttons["trash"]?.isEnabled = !selectedEntries.isEmpty && ready
        buttons["paste"]?.isEnabled = ready
        buttons["new"]?.isEnabled = ready
        removeRawsButton?.isEnabled = ready
    }
    private func applyFilter(selecting selection: [URL]? = nil, incremental: Bool = false) {
        sortGeneration += 1; let version = sortGeneration
        guard !isLoading else { return }
        let source = allEntries, query = search.stringValue, sort = self.sort, ascending = self.ascending, mode = viewMode, selected = selection ?? selectedEntries.map(\.url)
        Task {
            let result = await Task.detached(priority: .userInitiated) { BrowserListing.make(source, mode: mode, sort: sort, ascending: ascending, filter: query) }.value
            guard version == sortGeneration, !isLoading else { return }
            if incremental { installTransferListing(result) }
            else { listing = result; entries = result.entries; reloadTable(selecting: selected) }
        }
    }
    func applyTransferChanges(_ changes: [FileTransferChange]) {
        // A pending navigation takes its overlay from the active sessions. Any
        // update invalidates an in-flight sort of that navigation's snapshot.
        if isLoading { sortGeneration += 1; return }
        let relevant = changes.filter { $0.url.deletingLastPathComponent().path == currentDirectory.path }
        guard !relevant.isEmpty else { return }
        allEntries = FileTransferChange.applying(relevant, to: allEntries, in: currentDirectory, showHidden: showHidden)
        applyFilter(incremental: true)
    }
    private func installTransferListing(_ result: BrowserListing) {
        let old = entries, selected = Set(selectedEntries.map { result.representativeByURL[$0.url] ?? $0.url })
        let difference = result.entries.map(\.url).difference(from: old.map(\.url))
        let removed = IndexSet(difference.removals.compactMap { if case .remove(let index, _, _) = $0 { return index }; return nil })
        let inserted = IndexSet(difference.insertions.compactMap { if case .insert(let index, _, _) = $0 { return index }; return nil })
        updatingListing = true
        table.beginUpdates()
        listing = result; entries = result.entries
        table.removeRows(at: removed, withAnimation: [])
        table.insertRows(at: inserted, withAnimation: [])
        table.endUpdates()
        let selection = IndexSet(entries.indices.filter { selected.contains(entries[$0].url) })
        table.selectRowIndexes(selection, byExtendingSelection: false)
        grid.update(entries, selection: selection, photoGroups: listing.photoGroups)
        let oldByURL = Dictionary(uniqueKeysWithValues: old.map { ($0.url, $0) })
        let changed = IndexSet(entries.indices.filter { index in oldByURL[entries[index].url].map { $0 != entries[index] } ?? false })
        table.reloadData(forRowIndexes: changed, columnIndexes: IndexSet(integersIn: 0..<table.numberOfColumns))
        updatingListing = false
        updateListingSummary()
    }
    func reconcileTransfer(in directories: Set<String>) {
        if isLoading { deferredTransferRefresh.formUnion(directories); sortGeneration += 1 }
        else if directories.contains(currentDirectory.path) { navigate(currentDirectory, refresh: true) }
    }
    private func finishDeferredTransferRefresh() {
        let refresh = deferredTransferRefresh.contains(currentDirectory.path)
        deferredTransferRefresh.removeAll()
        if refresh { navigate(currentDirectory, refresh: true) }
    }
    func controlTextDidChange(_ obj: Notification) {
        guard obj.object as AnyObject? === search else { return }
        filterWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.applyFilter() }
        filterWork = work; DispatchQueue.main.asyncAfter(deadline: .now()+0.08, execute: work)
    }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            if control === pathField { pathField.stringValue = currentDirectory.path }
            else if control === search { search.stringValue = ""; applyFilter() }
            focusFiles(); return true
        }; return false
    }
    func numberOfRows(in tableView: NSTableView) -> Int { entries.count }
    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { FileRow() }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard entries.indices.contains(row), let column = tableColumn else { return nil }
        let entry = entries[row]; let id = column.identifier
        let cell = (table.makeView(withIdentifier: id, owner: self) as? FileCell) ?? FileCell(hasIcon: id.rawValue == "name")
        cell.identifier = id; cell.label.font = Retro.font(id.rawValue == "name" ? 12 : 10)
        switch id.rawValue {
        case "name": cell.label.stringValue = entry.name; cell.iconView.image = Retro.icon(Retro.iconKind(for: entry)); cell.toolTip = entry.url.path
        case "kind": cell.label.stringValue = entry.kind
        case "size": cell.label.stringValue = entry.isDirectory ? "—" : ByteCountFormatter.string(fromByteCount: entry.size, countStyle: .file)
        default: cell.label.stringValue = entry.modified.map { dateFormatter.string(from: $0) } ?? "—"
        }
        return cell
    }
    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !updatingListing else { return }
        grid.select(table.selectedRowIndexes)
        showSelectionInInspector(); updateStatus(); updateButtons()
        if isActive, QLPreviewPanel.sharedPreviewPanelExists(), QLPreviewPanel.shared()?.isVisible == true { quickLookURLs = selectedEntries.map(\.url); QLPreviewPanel.shared()?.reloadData() }
    }
    func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
        guard let descriptor = table.sortDescriptors.first, let key = descriptor.key, let sort = FileSort(rawValue: key) else { return }
        self.sort = sort; ascending = descriptor.ascending
        for column in table.tableColumns { column.headerCell.stringValue = column.identifier.rawValue.uppercased() + (column.identifier.rawValue == key ? (ascending ? " ↑" : " ↓") : "") }
        table.headerView?.needsDisplay = true; applyFilter()
    }

    @objc func goBack() {
        var next = intendedNavigation
        let child = next.current
        if let parent = next.back() { navigate(parent, newNavigation: next, selecting: child.map { [$0] } ?? []) }
    }
    @objc func goForward() { var next = intendedNavigation; if let child = next.forward() { navigate(child, newNavigation: next) } }
    func canNavigateDuringDrag(_ direction: DragNavigationDirection) -> Bool { direction == .back ? intendedNavigation.canGoBack : intendedNavigation.canGoForward }
    @objc func goUp() { goBack() }
    @objc func refresh() { sidebar.invalidate(currentDirectory); navigate(currentDirectory, refresh: true) }
    @objc func focusPath() { window?.makeFirstResponder(pathField); pathField.selectText(nil) }
    @objc func focusFilter() { window?.makeFirstResponder(search); search.selectText(nil) }
    @objc func enteredPath() {
        if ServerAddress.isServerInput(pathField.stringValue) {
            presentServerConnection(address: pathField.stringValue)
            pathField.stringValue = currentDirectory.path
            return
        }
        let input = (pathField.stringValue as NSString).expandingTildeInPath
        let url: URL
        if input.hasPrefix("file://"), let fileURL = URL(string: input), fileURL.isFileURL { url = fileURL }
        else if input.hasPrefix("/") { url = URL(fileURLWithPath: input) }
        else { url = currentDirectory.appendingPathComponent(input) }
        navigate(url); focusFiles()
    }
    @objc func openSelected() {
        guard !selectedEntries.isEmpty else { return }
        // A watcher refresh must not swallow a folder double-click. Its URL is
        // already known, and navigate() safely supersedes the older read.
        if selectedEntries.count == 1, let entry = selectedEntries.first, entry.isBrowsable { navigate(entry.url) }
        else if !isLoading { for entry in selectedEntries { NSWorkspace.shared.open(entry.url) } }
    }
    @objc func toggleHidden() {
        showHidden.toggle(); sidebar.showHidden = showHidden
        // The parent listing may be identical even though its selected child
        // folder has hidden contents. Update that preview independently.
        if isActive { inspector.setShowHidden(showHidden) }
        navigate(currentDirectory, refresh: true)
    }
    func focusFiles() { guard isActive else { return }; window?.makeFirstResponder(isGrid ? grid.collection : table) }
    @objc func showList() { setViewMode(.list) }
    @objc func showTiles() { setViewMode(.tiles) }
    @objc func showPhotos() { setViewMode(.photos) }
    func setGrid(_ enabled: Bool, persist: Bool = true) { setViewMode(enabled ? .tiles : .list, persist: persist) }
    func setViewMode(_ mode: FileViewMode, persist: Bool = true, selecting selection: [URL]? = nil) {
        let regroup = (viewMode == .photos) != (mode == .photos)
        let selected = selection ?? selectedEntries.map(\.url)
        viewMode = mode; listScroll.isHidden = isGrid; grid.isHidden = !isGrid
        listButton.state = mode == .list ? .on : .off
        tilesButton.state = mode == .tiles ? .on : .off
        photosButton.state = mode == .photos ? .on : .off
        photoToolbar.isHidden = mode != .photos; filesTop.constant = mode == .photos ? 146 : 106
        if regroup {
            entries = []; table.reloadData(); grid.reload([], selection: [])
            if isActive { inspector.show([]) }; updateButtons()
            applyFilter(selecting: selected)
        } else { grid.updateVisibility() }
        focusFiles()
        if persist && !suppressAlerts { UserDefaults.standard.set(mode.rawValue, forKey: "fileViewMode") }
    }
    @objc func showRawCompanion() {
        let raws = selectedEntries.flatMap { listing.photoGroups[$0.url]?.rawFiles.map(\.url) ?? [] }
        guard viewMode == .photos, !raws.isEmpty else { return }
        search.stringValue = ""; filterWork?.cancel()
        setViewMode(.list, selecting: raws)
    }
    @objc func showRawCleanup() {
        guard !isLoading, !operationInProgress, let window, window.attachedSheet == nil else { return }
        let controller = RawCleanupController(directory: currentDirectory)
        controller.onClose = { [weak self] in self?.rawCleanupController = nil }
        rawCleanupController = controller; controller.present(for: window)
    }
    @objc func toggleTerminal() {
        terminalVisible.toggle(); terminalSplit.setTerminalHidden(!terminalVisible)
        window?.contentView?.layoutSubtreeIfNeeded(); updateButtons()
        if terminalVisible { terminalPane.startIfNeeded(in: currentDirectory, testing: suppressAlerts); terminalPane.focus() }
        else { focusFiles() }
    }
    @objc func toggleInspector() {
        inspectorSplit.setInspectorHidden(!inspector.isHidden); workspace?.updateToggleButtons()
    }
    override func selectAll(_ sender: Any?) { table.selectAll(sender) }
    @objc func copy(_ sender: Any?) {
        guard !selectedEntries.isEmpty, !isLoading else { return }
        NSPasteboard.general.clearContents(); NSPasteboard.general.writeObjects(selectedEntries.map { $0.url as NSURL })
        status.stringValue = "\(selectedEntries.count) copied · ⌘V to paste · ⌥⌘V to move"
    }
    @objc func copyPath() {
        let paths = selectedEntries.isEmpty ? [currentDirectory.path] : selectedEntries.map { $0.url.path }
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(paths.joined(separator: "\n"), forType: .string)
        status.stringValue = "Full path copied"
    }
    @objc func paste(_ sender: Any?) { transferClipboard(move: false) }
    @objc func moveHere() { transferClipboard(move: true) }
    private func transferClipboard(move: Bool) {
        guard !isLoading, !operationInProgress else { return }
        guard let urls = NSPasteboard.general.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty else { NSSound.beep(); return }
        let directory = currentDirectory
        let pasteboardChange = NSPasteboard.general.changeCount
        transferFiles(urls, into: directory, move: move, completion: { succeeded in
            if move && succeeded && NSPasteboard.general.changeCount == pasteboardChange { NSPasteboard.general.clearContents() }
        })
    }
    func transferFiles(_ urls: [URL], into directory: URL, move: Bool,
                       work: (@Sendable (FileTransferReporter) throws -> ([URL], [String]))? = nil,
                       completion: ((Bool) -> Void)? = nil) {
        guard !isLoading, !operationInProgress, !urls.isEmpty, let workspace else { return }
        let session = FileTransferSession(sources: urls, destination: directory, moving: move, panes: [self], workspace: workspace)
        let reporter = session.reporter
        let conflictResolver = CopyConflictResolver { [weak workspace] conflict, reply in
            guard let workspace else { reply.resolve(CopyConflictDecision(.cancel)); return }
            workspace.copyConflicts.enqueue(conflict, reply: reply)
        }
        runOperation(label: move ? "Moving items…" : "Copying items…", transfer: session, work: {
            if let work { return try work(reporter) }
            let result = FileSystem.transferSelection(urls, into: directory, move: move,
                                                      resolveConflict: move ? nil : conflictResolver.resolve,
                                                      progress: reporter.report)
            return (result.urls, result.errors)
        }, completion: completion)
    }
    @objc func newFolder() {
        guard !operationInProgress, !isLoading else { return }
        var defaultName = "Untitled Folder"; var n = 2
        let names = Set(allEntries.map(\.name))
        while names.contains(defaultName) { defaultName = "Untitled Folder \(n)"; n += 1 }
        prompt(title: "New folder", message: "Create a folder in \(currentDirectory.lastPathComponent).", value: defaultName, button: "Create") { [weak self] name in
            guard let self else { return }; let directory = currentDirectory
            runOperation(label: "Creating folder…") { ([try FileSystem.createFolder(named: name, in: directory)], []) }
        }
    }
    @objc func groupSelected() {
        guard !operationInProgress, !isLoading, !selectedEntries.isEmpty else { return }
        let sources = selectedEntries.map(\.url), directory = currentDirectory
        prompt(title: "New folder with selection", message: "Move \(sources.count) selected item\(sources.count == 1 ? "" : "s") into a new folder here.", value: "New Folder", button: "Create & Move") { [weak self] name in
            self?.groupSelection(sources, named: name, in: directory)
        }
    }
    func groupSelection(_ sources: [URL], named name: String, in directory: URL) {
        runOperation(label: "Grouping selection…") { ([try FileSystem.groupSelection(sources, named: name, in: directory)], []) }
    }
    @objc func renameFile() {
        guard !operationInProgress, !isLoading, selectedEntries.count == 1, let entry = selectedEntries.first else { return }
        prompt(title: "Rename item", message: "Choose a new name for “\(entry.name)”.", value: entry.name, button: "Rename") { [weak self] name in
            self?.runOperation(label: "Renaming…") { ([try FileSystem.rename(entry.url, to: name)], []) }
        }
    }
    @objc func trashFiles() {
        guard !operationInProgress, !isLoading, !selectedEntries.isEmpty, let window else { return }
        let selected = selectedEntries
        let alert = NSAlert(); alert.messageText = "Move \(selected.count == 1 ? "“\(selected[0].name)”" : "\(selected.count) items") to Trash?"
        alert.informativeText = "You can recover these items from the Trash."; alert.addButton(withTitle: "Move to Trash"); alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            self?.runOperation(label: "Moving to Trash…") {
                var errors: [String] = []
                for entry in selected {
                    do { try FileManager.default.trashItem(at: entry.url, resultingItemURL: nil) }
                    catch { errors.append("\(entry.name): \(error.localizedDescription)") }
                }; return ([], errors)
            }
        }
    }
    func fileDragWriter(for row: Int) -> NSPasteboardWriting? {
        guard !isLoading, !operationInProgress, entries.indices.contains(row), window?.attachedSheet == nil else { return nil }
        let token = UUID().uuidString
        dragRecords[token] = (entries[row], currentDirectory)
        let item = NSPasteboardItem(); item.setString(token, forType: PaneFileDrag.pasteboardType)
        // Other apps consume standard file URLs. Keep one URL per item alongside
        // our internal move token; publishing a path never reads the file itself.
        item.setString(entries[row].url.absoluteString, forType: .fileURL)
        return item
    }
    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? { fileDragWriter(for: row) }
    func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession, willBeginAt screenPoint: NSPoint, forRowIndexes rowIndexes: IndexSet) { beginFileDrag(session) }
    func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) { endFileDrag() }
    private func beginFileDrag(_ session: NSDraggingSession) {
        if let payload = resolveFileDrag(session.draggingPasteboard) { workspace?.dragNavigation.begin(payload) }
    }
    func endFileDrag() {
        if workspace?.dragNavigation.drag?.source === self { workspace?.dragNavigation.end() }
        dragRecords.removeAll()
    }
    func resolveFileDrag(_ pasteboard: NSPasteboard) -> PaneFileDrag? {
        guard let items = pasteboard.pasteboardItems, !items.isEmpty else { return nil }
        let records = items.compactMap { $0.string(forType: PaneFileDrag.pasteboardType).flatMap { dragRecords[$0] } }
        guard records.count == items.count, let first = records.first, records.allSatisfy({ $0.directory == first.directory }) else { return nil }
        return PaneFileDrag(source: self, directory: first.directory, entries: records.map(\.entry))
    }
    func fileDropTarget(at windowPoint: NSPoint) -> PaneFileDropTarget {
        let background = PaneFileDropTarget(directory: currentDirectory, outline: nil)
        let row: Int
        let rect: NSRect
        if isGrid {
            let collection = grid.collection, point = collection.convert(windowPoint, from: nil)
            guard collection.visibleRect.contains(point), let index = collection.indexPathForItem(at: point),
                  let layout = collection.collectionViewLayout?.layoutAttributesForItem(at: index) else { return background }
            row = index.item
            rect = collection.convert(layout.frame.intersection(collection.visibleRect), to: fileDropSurface)
        } else {
            let point = table.convert(windowPoint, from: nil)
            guard table.visibleRect.contains(point) else { return background }
            row = table.row(at: point)
            guard row >= 0 else { return background }
            rect = table.convert(table.rect(ofRow: row).intersection(table.visibleRect), to: fileDropSurface)
        }
        guard entries.indices.contains(row), entries[row].isBrowsable else { return background }
        return PaneFileDropTarget(directory: entries[row].url, outline: rect)
    }
    func canReceiveFileDrag(_ drag: PaneFileDrag, into directory: URL? = nil, forNavigation: Bool = false) -> Bool {
        let destination = directory ?? currentDirectory
        guard let workspace, drag.source.workspace === workspace,
              workspace.allPanes.contains(where: { $0 === self }), workspace.allPanes.contains(where: { $0 === drag.source }),
              view.window != nil, !view.isHiddenOrHasHiddenAncestor, window?.attachedSheet == nil,
              !isLoading, !operationInProgress, !drag.source.isLoading, !drag.source.operationInProgress,
              !drag.entries.isEmpty, forNavigation || drag.directory.path != destination.path else { return false }
        // No disk or network calls in the drag loop. The background operation
        // repeats these checks against resolved paths before touching any files.
        return drag.entries.allSatisfy { entry in
            guard destination.path != entry.url.path else { return false }
            guard entry.isDirectory && !entry.isSymbolicLink else { return true }
            let path = entry.url.path
            return !destination.path.hasPrefix(path == "/" ? "/" : path + "/")
        }
    }
    @discardableResult func receiveFileDrag(_ drag: PaneFileDrag, into directory: URL? = nil) -> Bool {
        let destination = directory ?? currentDirectory
        guard canReceiveFileDrag(drag, into: destination) else { return false }
        let source = drag.source, origin = currentDirectory, urls = drag.entries.map(\.url)
        if source !== self { source.operationInProgress = true; source.status.stringValue = "Moving items…"; source.updateButtons() }
        let session = FileTransferSession(sources: urls, destination: destination, moving: true, panes: source === self ? [self] : [source, self], workspace: workspace!)
        let reporter = session.reporter
        runOperation(label: "Moving items…", transfer: session, work: {
            let moved = try FileSystem.moveSelection(urls, into: destination, progress: reporter.report)
            return (destination == origin ? moved : [destination], [])
        }) { [weak self] success in
            source.sidebar.invalidate(drag.directory)
            source.sidebar.invalidate(destination)
            if source !== self {
                source.operationInProgress = false
                source.reconcileTransfer(in: session.directories)
                source.updateButtons(); source.updateStatus()
            }
            // A failed rollback can leave items here; always reconcile the listing.
            if !success, let self, self.currentDirectory == origin, !self.isLoading { self.navigate(origin, refresh: true) }
        }
        return true
    }

    private func runOperation(label: String, transfer: FileTransferSession? = nil, work: @escaping @Sendable () throws -> ([URL], [String]), completion: ((Bool) -> Void)? = nil) {
        guard !operationInProgress else { return }
        operationInProgress = true; status.stringValue = label; updateButtons()
        let origin = currentDirectory
        Task {
            do {
                let (urls, errors) = try await FileOperationWorker.run(work)
                transfer?.finish()
                operationInProgress = false; sidebar.invalidate(origin)
                if currentDirectory == origin && !isLoading { navigate(origin, refresh: true, selecting: urls) }
                else if let transfer { reconcileTransfer(in: transfer.directories) }
                updateButtons(); completion?(errors.isEmpty && transfer?.wasCancelled != true)
                if !errors.isEmpty { showMessage("Some items couldn't be changed", errors.joined(separator: "\n")) }
            } catch {
                transfer?.finish(); operationInProgress = false
                if let transfer { reconcileTransfer(in: transfer.directories) }
                updateButtons(); updateStatus(); showError(error); completion?(false)
            }
        }
    }
    private func prompt(title: String, message: String, value: String, button: String, completion: @escaping (String) -> Void) {
        guard let window else { return }
        let alert = NSAlert(); alert.messageText = title; alert.informativeText = message
        let field = RetroTextField(value: value); field.frame = NSRect(x: 0, y: 0, width: 340, height: 30)
        field.font = Retro.font(); alert.accessoryView = field
        alert.addButton(withTitle: button); alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            do { try FileSystem.validateName(field.stringValue); completion(field.stringValue) }
            catch { self?.showError(error) }
        }
        field.selectText(nil)
    }
    func showError(_ error: Error) { showMessage("Couldn't complete that", error.localizedDescription) }
    func showMessage(_ title: String, _ message: String) {
        if suppressAlerts { fputs("\(title): \(message)\n", stderr); return }
        guard let window else { return }
        let alert = NSAlert(); alert.messageText = title; alert.informativeText = message; alert.alertStyle = .warning
        alert.beginSheetModal(for: window)
    }
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        let ready = !operationInProgress && !isLoading
        switch menuItem.action {
        case #selector(addCurrentFolderToPlaces): return !isLoading && !sidebar.containsPlace(currentDirectory)
        case #selector(addSelectedFoldersToPlaces): return ready && !selectedEntries.isEmpty && selectedEntries.allSatisfy(\.isBrowsable) && selectedEntries.contains { !sidebar.containsPlace($0.url) }
        case #selector(renameFile): return ready && selectedEntries.count == 1
        case #selector(groupSelected), #selector(copy(_:)), #selector(trashFiles), #selector(openSelected), #selector(toggleQuickLook): return ready && !selectedEntries.isEmpty
        case #selector(paste(_:)), #selector(moveHere): return ready && NSPasteboard.general.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
        case #selector(newFolder): return ready
        case #selector(goBack), #selector(goUp): return intendedNavigation.canGoBack
        case #selector(goForward): return intendedNavigation.canGoForward
        case #selector(toggleHidden): menuItem.state = showHidden ? .on : .off; return true
        case #selector(showList): menuItem.state = viewMode == .list ? .on : .off; return true
        case #selector(showTiles): menuItem.state = viewMode == .tiles ? .on : .off; return true
        case #selector(showPhotos): menuItem.state = viewMode == .photos ? .on : .off; return true
        case #selector(showRawCleanup): return ready
        case #selector(showRawCompanion): return ready && viewMode == .photos && selectedEntries.contains { !(listing.photoGroups[$0.url]?.rawFiles.isEmpty ?? true) }
        case #selector(toggleTerminal): menuItem.state = terminalVisible ? .on : .off; return true
        case #selector(toggleInspector): menuItem.state = inspector.isHidden ? .off : .on; return true
        default: return true
        }
    }
    @objc func toggleQuickLook() {
        guard !selectedEntries.isEmpty else { return }
        if let panel = QLPreviewPanel.shared(), panel.isVisible { panel.orderOut(nil); return }
        quickLookURLs = selectedEntries.map(\.url)
        QLPreviewPanel.shared()?.makeKeyAndOrderFront(nil)
    }
    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }
    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) { panel.dataSource = self; panel.delegate = self; panel.reloadData() }
    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) { panel.dataSource = nil; panel.delegate = nil }
    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { quickLookURLs.count }
    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! { quickLookURLs[index] as NSURL }
}
