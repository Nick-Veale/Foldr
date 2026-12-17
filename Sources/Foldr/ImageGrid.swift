import AppKit
import FoldrCore

final class FileCollection: NSCollectionView {
    var onOpen: (() -> Void)?
    var onRename: (() -> Void)?
    var onPreview: (() -> Void)?
    var onParent: (() -> Void)?
    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        if event.clickCount == 2, indexPathForItem(at: convert(event.locationInWindow, from: nil)) != nil { onOpen?() }
    }
    override func keyDown(with event: NSEvent) {
        if event.modifierFlags.intersection([.command, .control, .option]).isEmpty {
            if event.keyCode == 36 { onRename?(); return }
            if event.keyCode == 49 { onPreview?(); return }
        }
        if event.modifierFlags.contains(.command), event.keyCode == 125 { onOpen?(); return }
        if event.modifierFlags.contains(.command), event.keyCode == 126 { onParent?(); return }
        super.keyDown(with: event)
    }
    override func menu(for event: NSEvent) -> NSMenu? {
        if let path = indexPathForItem(at: convert(event.locationInWindow, from: nil)), !selectionIndexPaths.contains(path) {
            selectionIndexPaths = [path]
            (delegate as? ImageGrid)?.selectionChanged()
        }
        return menu
    }
}

final class ImageTile: NSCollectionViewItem, Themeable {
    private let preview = NSImageView()
    private let caption = Retro.label("", size: 11)
    private let badge = Retro.label("", size: 9, color: .muted)
    private var entry: FileEntry?
    private var ticket: ThumbnailPipeline.Ticket?
    private var hasThumbnail = false
    override func loadView() {
        view = Surface(role: .paper); view.wantsLayer = true
        preview.imageScaling = .scaleProportionallyUpOrDown
        caption.alignment = .center; caption.maximumNumberOfLines = 2; caption.lineBreakMode = .byTruncatingMiddle
        badge.alignment = .center; badge.isHidden = true
        let labels = NSStackView(views: [caption, badge]); labels.orientation = .vertical; labels.spacing = 3; labels.alignment = .centerX
        for child in [preview, labels] { view.addSubview(child); child.translatesAutoresizingMaskIntoConstraints = false }
        NSLayoutConstraint.activate([
            preview.topAnchor.constraint(equalTo: view.topAnchor, constant: 8), preview.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 10),
            preview.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -10), preview.heightAnchor.constraint(equalToConstant: 102),
            labels.topAnchor.constraint(equalTo: preview.bottomAnchor, constant: 7), labels.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 5),
            labels.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -5), labels.bottomAnchor.constraint(lessThanOrEqualTo: view.bottomAnchor, constant: -5),
            caption.widthAnchor.constraint(equalTo: labels.widthAnchor)
        ])
    }
    override var isSelected: Bool { didSet { applyTheme() } }
    func configure(_ entry: FileEntry, group: PhotoGroup? = nil) {
        _ = view; ticket?.cancel(); ticket = nil; self.entry = entry; hasThumbnail = false
        caption.stringValue = entry.name; view.toolTip = entry.url.path
        badge.stringValue = group?.badge ?? ""; badge.isHidden = group == nil
        if let group, !group.companions.isEmpty {
            view.toolTip = entry.url.path + "\nCompanions: " + group.companions.map(\.name).joined(separator: ", ") + "\nFile actions apply to " + entry.name
        }
        view.setAccessibilityLabel(entry.name + (group.map { ", " + $0.badge } ?? ""))
        preview.image = Retro.icon(Retro.iconKind(for: entry), size: 54); applyTheme()
    }
    func loadThumbnail() {
        guard !hasThumbnail, ticket == nil, let entry, entry.isImage else { return }
        ticket = ThumbnailPipeline.shared.request(entry, pixels: 320) { [weak self] thumbnail in
            guard let self, self.entry?.url == entry.url, let thumbnail else { return }
            self.hasThumbnail = true; self.preview.image = thumbnail.image
        }
    }
    func cancelThumbnail() { ticket?.cancel(); ticket = nil }
    override func prepareForReuse() { super.prepareForReuse(); cancelThumbnail(); entry = nil }
    func applyTheme() {
        guard isViewLoaded else { return }
        (view as? Surface)?.role = isSelected ? .selection : .paper
        (view as? Surface)?.applyTheme()
        (caption as? ThemeLabel)?.role = isSelected ? .selectionText : .ink
        (caption as? ThemeLabel)?.applyTheme()
        (badge as? ThemeLabel)?.role = isSelected ? .selectionText : .muted
        (badge as? ThemeLabel)?.applyTheme()
        if !hasThumbnail, let entry { preview.image = Retro.icon(Retro.iconKind(for: entry), size: 54) }
        view.layer?.borderWidth = isSelected ? 1 : 0; view.layer?.borderColor = Retro.ink.cgColor
    }
}

final class ImageGrid: NSScrollView, NSCollectionViewDataSource, NSCollectionViewDelegate, Themeable {
    let collection = FileCollection()
    private var entries: [FileEntry] = []
    private var photoGroups: [URL: PhotoGroup] = [:]
    var onSelection: ((IndexSet) -> Void)?
    var onDragWriter: ((Int) -> NSPasteboardWriting?)?
    var onDragBegan: ((NSDraggingSession) -> Void)?
    var onDragEnded: (() -> Void)?
    private var syncing = false
    private var thumbnailsSuspended = false
    override init(frame: NSRect) {
        super.init(frame: frame)
        let layout = NSCollectionViewFlowLayout()
        layout.itemSize = NSSize(width: 154, height: 150); layout.minimumInteritemSpacing = 10; layout.minimumLineSpacing = 12
        layout.sectionInset = NSEdgeInsets(top: 12, left: 16, bottom: 16, right: 16)
        collection.collectionViewLayout = layout
        collection.isSelectable = true; collection.allowsMultipleSelection = true
        collection.register(ImageTile.self, forItemWithIdentifier: .init("tile"))
        collection.dataSource = self; collection.delegate = self
        collection.setDraggingSourceOperationMask(.move, forLocal: true)
        collection.setDraggingSourceOperationMask(.copy, forLocal: false)
        collection.setAccessibilityLabel("Files as image tiles")
        documentView = collection; hasVerticalScroller = true; autohidesScrollers = true; borderType = .noBorder
        applyTheme()
    }
    required init?(coder: NSCoder) { fatalError() }
    func reload(_ entries: [FileEntry], selection: IndexSet, photoGroups: [URL: PhotoGroup] = [:], photos: Bool = false) {
        for case let tile as ImageTile in collection.visibleItems() { tile.cancelThumbnail() }
        syncing = true; self.entries = entries; self.photoGroups = photoGroups
        (collection.collectionViewLayout as? NSCollectionViewFlowLayout)?.itemSize = NSSize(width: 154, height: photos ? 174 : 150)
        collection.setAccessibilityLabel(photos ? "Photos grouped by filename" : "Files as image tiles")
        collection.reloadData(); collection.selectionIndexes = selection; syncing = false
    }
    func select(_ indexes: IndexSet) { syncing = true; collection.selectionIndexes = IndexSet(indexes.filter { $0 < entries.count }); syncing = false }
    func selectionChanged() { if !syncing { onSelection?(collection.selectionIndexes) } }
    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int { entries.count }
    func collectionView(_ collectionView: NSCollectionView, pasteboardWriterForItemAt indexPath: IndexPath) -> NSPasteboardWriting? { onDragWriter?(indexPath.item) }
    func collectionView(_ collectionView: NSCollectionView, draggingSession session: NSDraggingSession, willBeginAt screenPoint: NSPoint, forItemsAt indexPaths: Set<IndexPath>) { onDragBegan?(session) }
    func collectionView(_ collectionView: NSCollectionView, draggingSession session: NSDraggingSession, endedAt screenPoint: NSPoint, dragOperation operation: NSDragOperation) { onDragEnded?() }
    func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let item = collectionView.makeItem(withIdentifier: .init("tile"), for: indexPath) as! ImageTile
        let entry = entries[indexPath.item]
        item.configure(entry, group: photoGroups[entry.url]); return item
    }
    func collectionView(_ collectionView: NSCollectionView, willDisplay item: NSCollectionViewItem, forRepresentedObjectAt indexPath: IndexPath) {
        if !thumbnailsSuspended && !isHiddenOrHasHiddenAncestor { (item as? ImageTile)?.loadThumbnail() }
    }
    func collectionView(_ collectionView: NSCollectionView, didEndDisplaying item: NSCollectionViewItem, forRepresentedObjectAt indexPath: IndexPath) { (item as? ImageTile)?.cancelThumbnail() }
    func collectionView(_ collectionView: NSCollectionView, didSelectItemsAt indexPaths: Set<IndexPath>) { selectionChanged() }
    func collectionView(_ collectionView: NSCollectionView, didDeselectItemsAt indexPaths: Set<IndexPath>) { selectionChanged() }
    func updateVisibility() {
        for case let tile as ImageTile in collection.visibleItems() { if thumbnailsSuspended || isHiddenOrHasHiddenAncestor { tile.cancelThumbnail() } else { tile.loadThumbnail() } }
    }
    func suspendThumbnails(_ suspended: Bool) {
        thumbnailsSuspended = suspended
        updateVisibility()
    }
    func applyTheme() {
        backgroundColor = Retro.paper; collection.backgroundColors = [Retro.paper]
        for case let tile as ImageTile in collection.visibleItems() { tile.applyTheme() }
    }
}
