import AppKit
import FoldrCore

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
    private var homeDirectory: URL { documentationRoot ?? FileManager.default.homeDirectoryForCurrentUser }
    private var generation = 0
    private var roots: [TreeNode] = []
    private var placeButtons: [(URL, NSButton, PixelIcon)] = []
    private(set) var mountedLocations: [MountedLocation] = []
    private var volumeGeneration = 0
    private lazy var connectButton = RetroButton("Connect to server…", icon: .network, target: self, action: #selector(connectServer))

    init(role: ThemeRole = .sidebar, documentationRoot: URL? = nil) {
        self.documentationRoot = documentationRoot
        super.init(role: role)
        let home = homeDirectory
        let stack = NSStackView(); stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 5
        addSubview(stack); stack.translatesAutoresizingMaskIntoConstraints = false
        let heading = Retro.label("PLACES", size: 10, bold: true, color: .muted)
        stack.addArrangedSubview(heading)
        stack.setCustomSpacing(12, after: heading)
        let places: [(String, URL, PixelIcon)] = [
            ("Home", home, .home), ("Desktop", home.appendingPathComponent("Desktop"), .desktop),
            ("Documents", home.appendingPathComponent("Documents"), .file), ("Downloads", home.appendingPathComponent("Downloads"), .download),
            ("Pictures", home.appendingPathComponent("Pictures"), .image), ("Macintosh HD", URL(fileURLWithPath: "/"), .disk)
        ]
        for (name, url, icon) in places {
            let button = NSButton(title: "  " + name, target: self, action: #selector(goPlace(_:)))
            button.isBordered = false; button.alignment = .left; button.font = Retro.font(12)
            button.image = Retro.icon(icon, size: 23); button.imagePosition = .imageLeading
            button.contentTintColor = Retro.ink; button.setAccessibilityLabel(name)
            button.toolTip = url.path
            stack.addArrangedSubview(button); button.heightAnchor.constraint(equalToConstant: 33).isActive = true
            button.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            placeButtons.append((url, button, icon))
        }
        let divider = Retro.divider(); stack.addArrangedSubview(divider)
        divider.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true; divider.heightAnchor.constraint(equalToConstant: 1).isActive = true
        stack.setCustomSpacing(18, after: divider)
        let treeLabel = Retro.label("FOLDERS & VOLUMES", size: 10, bold: true, color: .muted)
        stack.addArrangedSubview(treeLabel)
        NSLayoutConstraint.activate([stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18), stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12), stack.topAnchor.constraint(equalTo: topAnchor, constant: 22)])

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
        NSLayoutConstraint.activate([scroll.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6), scroll.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6), scroll.topAnchor.constraint(equalTo: stack.bottomAnchor, constant: 12), scroll.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -86)])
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
            let locals = roots.filter { $0.url.path == "/" || $0.url == homeDirectory }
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
        for (_, button, icon) in placeButtons {
            button.image = Retro.icon(icon, size: 23); button.contentTintColor = Retro.ink
            button.font = Retro.font(12, bold: button.font.map { NSFontManager.shared.weight(of: $0) > 5 } ?? false)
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
