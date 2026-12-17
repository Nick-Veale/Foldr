import AppKit
import FoldrCore

final class FolderPreviewLoader {
    static let shared = FolderPreviewLoader()
    private let workers = OperationQueue()
    private let read: (URL, Bool, Operation) throws -> FolderPreviewSnapshot
    init(read: ((URL, Bool, Operation) throws -> FolderPreviewSnapshot)? = nil) {
        self.read = read ?? { url, hidden, operation in
            try FolderPreviewSnapshot.read(url, showHidden: hidden, isCancelled: { operation.isCancelled })
        }
        workers.maxConcurrentOperationCount = 2; workers.qualityOfService = .userInitiated
    }
    func request(_ url: URL, showHidden: Bool, completion: @escaping (Result<FolderPreviewSnapshot, Error>) -> Void) -> ThumbnailPipeline.Ticket {
        let operation = BlockOperation(), read = self.read
        operation.addExecutionBlock { [weak operation] in
            guard let operation, !operation.isCancelled else { return }
            let result = Result { try read(url, showHidden, operation) }
            guard !operation.isCancelled else { return }
            DispatchQueue.main.async {
                guard !operation.isCancelled else { return }
                completion(result)
            }
        }
        workers.addOperation(operation)
        return ThumbnailPipeline.Ticket { operation.cancel() }
    }
}

private final class FolderContentsTable: NSTableView {
    // These rows are a preview, not a second file selection. File commands keep
    // targeting the main selection until the user reveals a child there.
    override var acceptsFirstResponder: Bool { false }
}

final class FolderContentsView: Surface, NSTableViewDataSource, NSTableViewDelegate {
    let scroll = NSScrollView()
    private let table = FolderContentsTable()
    private let message = Retro.label("", size: 11, color: .muted)
    private(set) var items: [FolderPreviewItem] = []
    var onReveal: ((URL) -> Void)?
    override init(role: ThemeRole = .paper) {
        super.init(role: role)
        let column = NSTableColumn(identifier: .init("name")); column.minWidth = 100
        table.addTableColumn(column); table.headerView = nil
        table.rowHeight = 30; table.intercellSpacing = .zero
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        table.selectionHighlightStyle = .none; table.focusRingType = .none
        table.delegate = self; table.dataSource = self
        table.target = self; table.doubleAction = #selector(revealClickedItem)
        table.setAccessibilityLabel("Folder contents preview")
        scroll.documentView = table; scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true
        scroll.borderType = .noBorder; addSubview(scroll); scroll.pinEdges(to: self)
        message.maximumNumberOfLines = 3; message.alignment = .center
        addSubview(message); message.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([message.centerXAnchor.constraint(equalTo: centerXAnchor), message.centerYAnchor.constraint(equalTo: centerYAnchor), message.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 12), message.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -12)])
        applyTheme()
    }
    required init?(coder: NSCoder) { fatalError() }
    func show(_ snapshot: FolderPreviewSnapshot?, showHidden: Bool = false, error: String? = nil, resetScroll: Bool = true) {
        let origin = scroll.contentView.bounds.origin
        toolTip = nil
        items = snapshot?.items ?? []; table.reloadData()
        message.stringValue = error ?? (showHidden ? "Folder is empty." : "No visible items.")
        message.isHidden = !items.isEmpty
        scroll.contentView.scroll(to: resetScroll ? .zero : origin); scroll.reflectScrolledClipView(scroll.contentView)
    }
    override func applyTheme() {
        super.applyTheme()
        table.backgroundColor = Retro.paper; scroll.backgroundColor = Retro.paper
        (message as? ThemeLabel)?.applyTheme(); table.reloadData()
    }
    func numberOfRows(in tableView: NSTableView) -> Int { items.count }
    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { false }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard items.indices.contains(row) else { return nil }
        let id = NSUserInterfaceItemIdentifier("folder-preview-name")
        let cell = tableView.makeView(withIdentifier: id, owner: self) as? FileCell ?? FileCell(hasIcon: true)
        cell.identifier = id
        let item = items[row]
        cell.label.stringValue = item.name; cell.label.font = Retro.font(11)
        (cell.label as? ThemeLabel)?.applyTheme()
        let icon: PixelIcon = item.isFolder ? .folder : (FileEntry.imageExtensions.contains(item.url.pathExtension.lowercased()) ? .image : .file)
        cell.iconView.image = Retro.icon(icon, size: 20)
        cell.toolTip = item.name + (item.isSymbolicLink ? " (link)" : "") + "\nDouble-click to reveal in the file view"
        return cell
    }
    @objc private func revealClickedItem() { reveal(row: table.clickedRow) }
    func reveal(row: Int) {
        guard items.indices.contains(row) else { return }
        onReveal?(items[row].url)
    }
}
