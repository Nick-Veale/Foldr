import AppKit
import FoldrCore

private final class PlacesDocumentView: NSView {
    override var isFlipped: Bool { true }
}

private struct PlaceIconChoice {
    let url: URL
    let icon: PlaceIcon?
}

final class TreeNode {
    let url: URL
    let title: String
    let icon: PixelIcon
    var children: [TreeNode] = []
    var loaded = false
    var loading = false
    init(_ url: URL, title: String? = nil, icon: PixelIcon = .folder) {
        self.url = url; self.title = title ?? url.lastPathComponent; self.icon = icon
    }
}

final class Sidebar: Surface, NSOutlineViewDataSource, NSOutlineViewDelegate {
    let outline = NSOutlineView()
    var onNavigate: ((URL) -> Void)?
    var onError: ((Error) -> Void)?
    var onConnect: (() -> Void)?
    var showHidden = false { didSet { reloadTree() } }
    private let reader = DirectoryReader()
    private let documentationRoot: URL?
    private let placesStore: PlacesStore
    var places: [URL] { placesStore.folders }
    let placesScroll = NSScrollView()
    private let placesDocument = PlacesDocumentView()
    private var placesHeight: NSLayoutConstraint!
    private var highlightedDirectory: URL?
    private var sizingPlaces = false
    private lazy var addPlaceButton = RetroButton("+", target: self, action: #selector(choosePlaces))
    private var homeDirectory: URL { documentationRoot ?? FileManager.default.homeDirectoryForCurrentUser }
    private var generation = 0
    private var roots: [TreeNode] = []
    private var placeButtons: [(URL, NSButton, PixelIcon)] = []
    private(set) var mountedLocations: [MountedLocation] = []
    private var volumeGeneration = 0
    private lazy var connectButton = RetroButton("Connect to server…", icon: .network, target: self, action: #selector(connectServer))

    init(role: ThemeRole = .sidebar, documentationRoot: URL? = nil, placesStore: PlacesStore? = nil) {
        self.documentationRoot = documentationRoot
        // Public screenshots always start with the staged defaults, even if a
        // real Places store was supplied. Never expose personal folder names.
        self.placesStore = documentationRoot.map { PlacesStore(preferences: nil, home: $0) } ?? placesStore ?? PlacesStore()
        super.init(role: role)
        let headingRow = NSView()
        addSubview(headingRow); headingRow.translatesAutoresizingMaskIntoConstraints = false
        let heading = Retro.label("PLACES", size: 10, bold: true, color: .muted)
        headingRow.addSubview(heading); heading.translatesAutoresizingMaskIntoConstraints = false
        headingRow.addSubview(addPlaceButton); addPlaceButton.translatesAutoresizingMaskIntoConstraints = false
        addPlaceButton.toolTip = "Add folders to Places"
        addPlaceButton.setAccessibilityLabel("Add folders to Places")
        placesScroll.documentView = placesDocument
        placesScroll.hasVerticalScroller = true; placesScroll.autohidesScrollers = true
        placesScroll.drawsBackground = false; placesScroll.contentView.drawsBackground = false
        placesScroll.setAccessibilityLabel("Places")
        addSubview(placesScroll); placesScroll.translatesAutoresizingMaskIntoConstraints = false
        placesHeight = placesScroll.heightAnchor.constraint(equalToConstant: 223); placesHeight.priority = .init(749)
        let divider = Retro.divider(); addSubview(divider); divider.translatesAutoresizingMaskIntoConstraints = false
        let treeLabel = Retro.label("FOLDERS & VOLUMES", size: 10, bold: true, color: .muted)
        addSubview(treeLabel); treeLabel.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            headingRow.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18), headingRow.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            headingRow.topAnchor.constraint(equalTo: topAnchor, constant: 18), headingRow.heightAnchor.constraint(equalToConstant: 24),
            heading.leadingAnchor.constraint(equalTo: headingRow.leadingAnchor), heading.centerYAnchor.constraint(equalTo: headingRow.centerYAnchor),
            addPlaceButton.trailingAnchor.constraint(equalTo: headingRow.trailingAnchor), addPlaceButton.topAnchor.constraint(equalTo: headingRow.topAnchor),
            addPlaceButton.widthAnchor.constraint(equalToConstant: 24), addPlaceButton.heightAnchor.constraint(equalToConstant: 24),
            placesScroll.leadingAnchor.constraint(equalTo: headingRow.leadingAnchor), placesScroll.trailingAnchor.constraint(equalTo: headingRow.trailingAnchor),
            placesScroll.topAnchor.constraint(equalTo: headingRow.bottomAnchor, constant: 8), placesHeight,
            placesScroll.heightAnchor.constraint(lessThanOrEqualTo: heightAnchor, multiplier: 0.48),
            placesScroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 0),
            divider.leadingAnchor.constraint(equalTo: headingRow.leadingAnchor), divider.trailingAnchor.constraint(equalTo: headingRow.trailingAnchor),
            divider.topAnchor.constraint(equalTo: placesScroll.bottomAnchor, constant: 12), divider.heightAnchor.constraint(equalToConstant: 1),
            treeLabel.leadingAnchor.constraint(equalTo: headingRow.leadingAnchor), treeLabel.trailingAnchor.constraint(equalTo: headingRow.trailingAnchor),
            treeLabel.topAnchor.constraint(equalTo: divider.bottomAnchor, constant: 18)
        ])
        rebuildPlaces()

        let column = NSTableColumn(identifier: .init("folder")); column.width = 190
        outline.addTableColumn(column); outline.outlineTableColumn = column
        outline.headerView = nil; outline.rowHeight = 29; outline.indentationPerLevel = 14
        outline.backgroundColor = Retro.color(.sidebar); outline.dataSource = self; outline.delegate = self
        outline.focusRingType = .none; outline.selectionHighlightStyle = .regular
        outline.target = self; outline.action = #selector(goTree)
        outline.setAccessibilityLabel("Folder tree")
        let scroll = NSScrollView(); scroll.documentView = outline; scroll.hasVerticalScroller = true; scroll.drawsBackground = false
        scroll.contentView.drawsBackground = false
        addSubview(scroll); scroll.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([scroll.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6), scroll.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6), scroll.topAnchor.constraint(equalTo: treeLabel.bottomAnchor, constant: 12), scroll.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -86), scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 100)])
        addSubview(connectButton); connectButton.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([connectButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12), connectButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12), connectButton.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -44)])
        connectButton.toolTip = "Connect to a network file server (⌘K)"
        let footer = Retro.label("FOLDR / VERSION 0.5", size: 9, color: .muted)
        addSubview(footer); footer.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([footer.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18), footer.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -20)])
        reloadTree()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification, NSWorkspace.didRenameVolumeNotification] {
            center.addObserver(self, selector: #selector(volumesChanged), name: name, object: nil)
        }
        refreshVolumes()
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { NSWorkspace.shared.notificationCenter.removeObserver(self) }
    func containsPlace(_ url: URL) -> Bool { placesStore.contains(url) }
    @objc func choosePlaces() {
        guard let window, window.attachedSheet == nil else { return }
        let panel = NSOpenPanel()
        panel.title = "Add folders to Places"; panel.prompt = "Add to Places"
        panel.canChooseFiles = false; panel.canChooseDirectories = true; panel.allowsMultipleSelection = true
        panel.canCreateDirectories = false; panel.treatsFilePackagesAsDirectories = false
        panel.directoryURL = highlightedDirectory ?? homeDirectory
        panel.beginSheetModal(for: window) { [weak self] response in
            if response == .OK { self?.addPlaces(panel.urls) }
        }
    }
    func addPlaces(_ urls: [URL]) {
        guard placesStore.add(urls) else { return }
        rebuildPlaces(); layoutSubtreeIfNeeded()
        if let last = placeButtons.last { placesDocument.scrollToVisible(last.1.frame) }
    }
    func removePlace(_ url: URL) {
        guard placesStore.remove(url) else { return }
        rebuildPlaces()
    }
    @objc private func removePlaceItem(_ sender: NSMenuItem) {
        if let url = sender.representedObject as? URL { removePlace(url) }
    }
    @objc private func changePlaceIcon(_ sender: NSMenuItem) {
        guard let choice = sender.representedObject as? PlaceIconChoice,
              placesStore.setIcon(choice.icon, for: choice.url),
              let index = placeButtons.firstIndex(where: { $0.0.path == choice.url.path }) else { return }
        let icon = choice.icon?.pixelIcon ?? defaultPlace(choice.url).icon
        placeButtons[index].2 = icon
        let button = placeButtons[index].1
        button.image = Retro.icon(icon, size: 23)
        button.menu = placeMenu(for: choice.url)
        // Keep the existing button, focus, and scroll position. No listing or
        // tree reload is needed when changing a shortcut's appearance.
    }
    private func defaultPlace(_ url: URL) -> (title: String, icon: PixelIcon) {
        let home = homeDirectory
        let defaults: [(String, URL, PixelIcon)] = [
            ("Home", home, .home), ("Desktop", home.appendingPathComponent("Desktop"), .desktop),
            ("Documents", home.appendingPathComponent("Documents"), .file), ("Downloads", home.appendingPathComponent("Downloads"), .download),
            ("Pictures", home.appendingPathComponent("Pictures"), .image), ("Macintosh HD", URL(fileURLWithPath: "/"), .disk)
        ]
        let match = defaults.first { $0.1.standardizedFileURL.path == url.path }
        return (match?.0 ?? url.lastPathComponent, match?.2 ?? .folder)
    }
    private func placeMenu(for url: URL) -> NSMenu {
        let menu = NSMenu(), choices = NSMenu(title: "Change Icon")
        let change = NSMenuItem(title: "Change Icon", action: nil, keyEquivalent: "")
        change.representedObject = url; change.submenu = choices; menu.addItem(change)
        let selected = placesStore.icon(for: url)
        func addChoice(_ icon: PlaceIcon?) {
            let item = NSMenuItem(title: icon?.title ?? "Default", action: #selector(changePlaceIcon(_:)), keyEquivalent: "")
            item.target = self; item.representedObject = PlaceIconChoice(url: url, icon: icon)
            item.image = Retro.icon(icon?.pixelIcon ?? defaultPlace(url).icon, size: 18)
            item.state = selected == icon ? .on : .off
            choices.addItem(item)
        }
        addChoice(nil); choices.addItem(.separator())
        PlaceIcon.allCases.forEach { addChoice($0) }
        menu.addItem(.separator())
        let remove = NSMenuItem(title: "Remove from Places", action: #selector(removePlaceItem(_:)), keyEquivalent: "")
        remove.target = self; remove.representedObject = url; menu.addItem(remove)
        return menu
    }
    private func rebuildPlaces() {
        placesDocument.subviews.forEach { $0.removeFromSuperview() }; placeButtons.removeAll()
        for url in places {
            let standard = defaultPlace(url)
            let title = standard.title, icon = placesStore.icon(for: url)?.pixelIcon ?? standard.icon
            let button = NSButton(title: "  " + title, target: self, action: #selector(goPlace(_:)))
            button.isBordered = false; button.alignment = .left; button.font = Retro.font(12)
            button.cell?.lineBreakMode = .byTruncatingMiddle
            button.image = Retro.icon(icon, size: 23); button.imagePosition = .imageLeading
            button.contentTintColor = Retro.ink; button.setAccessibilityLabel(title)
            button.toolTip = url.path + "\nRight-click to change icon or remove from Places"
            button.menu = placeMenu(for: url)
            placesDocument.addSubview(button); placeButtons.append((url, button, icon))
        }
        if places.isEmpty {
            placesDocument.addSubview(Retro.label("No folders yet", size: 11, color: .muted))
        }
        // Bound the preferred viewport too: AppKit uses it when calculating the
        // window's minimum fitting size, even though the constraint can shrink.
        placesHeight.constant = min(223, CGFloat(max(1, places.count)) * 38 - 5)
        if let highlightedDirectory { highlight(highlightedDirectory) }
        needsLayout = true
    }
    override func layout() {
        super.layout()
        guard !sizingPlaces else { return }
        sizingPlaces = true; defer { sizingPlaces = false }
        let size = NSSize(width: max(0, placesScroll.contentSize.width), height: CGFloat(max(1, places.count)) * 38 - 5)
        if placesDocument.frame.size != size { placesDocument.setFrameSize(size) }
        for (index, view) in placesDocument.subviews.enumerated() {
            view.frame = NSRect(x: 0, y: CGFloat(index) * 38, width: size.width, height: 33)
        }
        let clip = placesScroll.contentView
        if clip.bounds.minY > max(0, size.height - clip.bounds.height) {
            clip.scroll(to: NSPoint(x: 0, y: max(0, size.height - clip.bounds.height))); placesScroll.reflectScrolledClipView(clip)
        }
    }
    @objc private func connectServer() { onConnect?() }
    @objc private func volumesChanged() { refreshVolumes() }
    func refreshVolumes() {
        // Documentation captures show only their staged fixture, never host/share names.
        guard documentationRoot == nil else { return }
        volumeGeneration += 1; let token = volumeGeneration
        Task { [weak self] in
            let locations = await Task.detached(priority: .utility) { MountedVolumes.read() }.value
            guard let self, token == volumeGeneration, locations != mountedLocations else { return }
            mountedLocations = locations
            // Keep expanded local branches intact when network shares appear/disappear.
            let locals = roots.filter { $0.url.path == "/" || $0.url == self.homeDirectory }
            roots = volumeNodes() + locals
            outline.reloadData()
            for root in roots where root.icon == .network && root.loaded { outline.expandItem(root) }
        }
    }
    private func volumeNodes() -> [TreeNode] {
        let grouped = Dictionary(grouping: mountedLocations.filter(\.isNetwork), by: { $0.server ?? "Network" })
        var nodes = grouped.keys.sorted().map { host -> TreeNode in
            let title = host.components(separatedBy: "._").first ?? host
            let node = TreeNode(URL(fileURLWithPath: "/Volumes"), title: title, icon: .network)
            node.loaded = true
            node.children = grouped[host]!.map { TreeNode($0.url, title: $0.name, icon: .network) }
            return node
        }
        nodes += mountedLocations.filter { !$0.isNetwork }.map { TreeNode($0.url, title: $0.name, icon: .disk) }
        return nodes
    }
    override func applyTheme() {
        super.applyTheme(); outline.backgroundColor = Retro.color(.sidebar)
        for (url, button, icon) in placeButtons {
            button.image = Retro.icon(icon, size: 23); button.contentTintColor = Retro.ink
            button.font = Retro.font(12, bold: button.font.map { NSFontManager.shared.weight(of: $0) > 5 } ?? false)
            button.menu = placeMenu(for: url)
        }
        outline.reloadData()
    }
    @objc private func goPlace(_ sender: NSButton) {
        if let place = placeButtons.first(where: { $0.1 === sender }) { onNavigate?(place.0) }
    }
    @objc private func goTree() {
        guard let node = outline.item(atRow: outline.clickedRow) as? TreeNode else { return }
        onNavigate?(node.url)
    }
    func highlight(_ url: URL) {
        highlightedDirectory = url
        for (place, button, _) in placeButtons {
            button.font = Retro.font(12, bold: place.standardizedFileURL == url.standardizedFileURL)
        }
    }
    func reloadTree() {
        generation += 1
        roots = volumeNodes() + [TreeNode(homeDirectory, title: documentationRoot == nil ? nil : "Demo workspace", icon: .home), TreeNode(URL(fileURLWithPath: "/"), title: "Macintosh HD", icon: .disk)]
        outline.reloadData()
        for root in roots where root.icon == .network && root.loaded { outline.expandItem(root) }
    }
    func invalidate(_ directory: URL) {
        func refresh(_ nodes: [TreeNode]) {
            for node in nodes {
                if node.url.standardizedFileURL == directory.standardizedFileURL {
                    node.loaded = false
                    if outline.isItemExpanded(node) { load(node) }
                } else { refresh(node.children) }
            }
        }
        refresh(roots)
    }
    private func load(_ node: TreeNode) {
        guard !node.loading else { return }
        node.loading = true
        let request = generation
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let entries = try await reader.listing(node.url, showHidden: showHidden, sort: .name, ascending: true, filter: "")
                guard request == generation else { return }
                node.children = entries.filter(\.isBrowsable).map { TreeNode($0.url) }
                node.loaded = true; node.loading = false
                outline.reloadItem(node, reloadChildren: true)
            } catch {
                node.loading = false
                outline.collapseItem(node)
                onError?(error)
            }
        }
    }
    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int { (item as? TreeNode)?.children.count ?? roots.count }
    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any { ((item as? TreeNode)?.children ?? roots)[index] }
    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool { guard let n = item as? TreeNode else { return false }; return !n.loaded || !n.children.isEmpty }
    func outlineViewItemWillExpand(_ notification: Notification) { if let node = notification.userInfo?["NSObject"] as? TreeNode, !node.loaded { load(node) } }
    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let node = item as? TreeNode else { return nil }
        let id = NSUserInterfaceItemIdentifier("treeCell")
        let cell = (outlineView.makeView(withIdentifier: id, owner: self) as? FileCell) ?? FileCell(hasIcon: true)
        cell.identifier = id; cell.label.stringValue = node.title; cell.label.font = Retro.font(11)
        cell.iconView.image = Retro.icon(node.icon, size: 22); cell.toolTip = node.url.path
        return cell
    }
    func outlineView(_ outlineView: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? { FileRow() }
}
