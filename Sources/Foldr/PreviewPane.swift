import AppKit
import ImageIO
import Quartz
import FoldrCore

final class PreviewCanvas: NSView {
    private static let backgrounds = NSCache<NSString, NSColor>()
    var image: NSImage? { didSet { needsDisplay = true } }
    var isThumbnail = false
    private var checkerboard: NSColor {
        let key = AppearanceSettings.shared.theme.rawValue as NSString
        if let cached = Self.backgrounds.object(forKey: key) { return cached }
        let paper = Retro.paper, panel = Retro.panel
        let tile = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
            paper.setFill(); rect.fill(); panel.setFill()
            NSRect(x: 0, y: 0, width: 8, height: 8).fill()
            NSRect(x: 8, y: 8, width: 8, height: 8).fill()
            return true
        }
        let color = NSColor(patternImage: tile)
        Self.backgrounds.setObject(color, forKey: key)
        return color
    }
    override func draw(_ dirtyRect: NSRect) {
        // One cached pattern fill stays cheap even during wide-pane live resizing.
        checkerboard.setFill(); bounds.fill()
        if let image {
            let maxSize: CGFloat = isThumbnail ? bounds.width - 24 : 68
            let ratio = min(maxSize / max(image.size.width, 1), (bounds.height - 24) / max(image.size.height, 1))
            let size = NSSize(width: image.size.width * ratio, height: image.size.height * ratio)
            image.draw(in: NSRect(x: (bounds.width-size.width)/2, y: (bounds.height-size.height)/2, width: size.width, height: size.height))
        }
        Retro.line.setStroke(); NSBezierPath(rect: bounds.insetBy(dx: 0.5, dy: 0.5)).stroke()
    }
}

private final class PreviewDocument: Surface {
    override var isFlipped: Bool { true }
}

final class PreviewPane: Surface {
    private let canvas = PreviewCanvas()
    private let previewHost = Surface(role: .paper)
    let documentText = DocumentTextView(frame: .zero)
    let folderContents = FolderContentsView()
    private(set) var quickLook: QLPreviewView?
    private let documents: DocumentPreviewLoader
    private let folders: FolderPreviewLoader
    private let folderWatcher = DirectoryWatcher()
    private var folderShowHidden = false
    private var documentReady = false
    private var documentLoading = false
    let contentScroll = NSScrollView()
    private var previewHeight: NSLayoutConstraint!
    private var resizeWork: DispatchWorkItem?
    private var requestedPixels = 0
    private(set) var loadedPixelLimit = 0
    var previewSize: NSSize { previewHost.bounds.size }
    private let name = Retro.label("A closer look.", size: 14, bold: true)
    private let kind = Retro.label("Select a file to inspect it.", size: 11, color: .muted)
    private let companions = Retro.label("", size: 11, color: .muted)
    private let sizeValue = Retro.label("—", size: 11)
    private let dateValue = Retro.label("—", size: 11)
    private let path = Retro.label("", size: 10, color: .muted)
    private let dimensions = Retro.label("", size: 10, color: .muted)
    private let note = Retro.label("SPACE TO QUICK LOOK", size: 9, color: .muted)
    private var generation = 0
    private var currentEntry: FileEntry?
    private var ticket: ThumbnailPipeline.Ticket?
    private var loadingSuspended = false
    var hasImagePreview: Bool { canvas.isThumbnail }
    var hasTextPreview: Bool { !documentText.isHidden && documentReady }
    var hasFolderPreview: Bool { !folderContents.isHidden && documentReady }
    var previewDetail: String { dimensions.stringValue }
    var previewedURL: URL? { currentEntry?.url }
    var onOpen: (() -> Void)?
    var onRevealChild: ((URL) -> Void)?
    private lazy var openButton = RetroButton("Open file", target: self, action: #selector(openFile))

    init(role: ThemeRole = .paper, documents: DocumentPreviewLoader = .shared, folders: FolderPreviewLoader = .shared) {
        self.documents = documents; self.folders = folders
        super.init(role: role)
        let stack = NSStackView(); stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 13
        contentScroll.hasVerticalScroller = true; contentScroll.autohidesScrollers = true
        contentScroll.borderType = .noBorder; contentScroll.backgroundColor = Retro.paper
        addSubview(contentScroll); contentScroll.pinEdges(to: self)
        let document = PreviewDocument(role: .paper)
        document.translatesAutoresizingMaskIntoConstraints = false
        contentScroll.documentView = document
        document.widthAnchor.constraint(equalTo: contentScroll.contentView.widthAnchor).isActive = true
        document.addSubview(stack); stack.translatesAutoresizingMaskIntoConstraints = false
        let title = Retro.label("INSPECTOR", size: 10, bold: true, color: .muted)
        stack.addArrangedSubview(title); stack.setCustomSpacing(20, after: title)
        previewHost.addSubview(canvas); canvas.pinEdges(to: previewHost)
        previewHost.addSubview(documentText); documentText.pinEdges(to: previewHost); documentText.isHidden = true
        previewHost.addSubview(folderContents); folderContents.pinEdges(to: previewHost); folderContents.isHidden = true
        folderContents.onReveal = { [weak self] in self?.onRevealChild?($0) }
        stack.addArrangedSubview(previewHost); stack.setCustomSpacing(18, after: previewHost)
        name.maximumNumberOfLines = 3; name.lineBreakMode = .byWordWrapping
        stack.addArrangedSubview(name); stack.addArrangedSubview(kind)
        companions.maximumNumberOfLines = 4; companions.lineBreakMode = .byWordWrapping; companions.isHidden = true
        stack.addArrangedSubview(companions)
        let line = Retro.divider(); stack.addArrangedSubview(line); line.heightAnchor.constraint(equalToConstant: 1).isActive = true
        for (label, value) in [("Size", sizeValue), ("Modified", dateValue)] {
            let row = NSStackView(views: [Retro.label(label, size: 10, color: .muted), value]); row.distribution = .equalSpacing
            stack.addArrangedSubview(row); row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        dimensions.maximumNumberOfLines = 2; dimensions.lineBreakMode = .byWordWrapping
        stack.addArrangedSubview(dimensions)
        stack.addArrangedSubview(Retro.label("LOCATION", size: 9, bold: true, color: .muted))
        path.maximumNumberOfLines = 5; path.lineBreakMode = .byCharWrapping; path.isSelectable = true
        stack.addArrangedSubview(path); stack.setCustomSpacing(20, after: path)
        stack.addArrangedSubview(openButton); stack.addArrangedSubview(note)
        for view in [previewHost, name, kind, companions, line, path, openButton, dimensions, note] { view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        previewHeight = previewHost.heightAnchor.constraint(equalToConstant: 175)
        NSLayoutConstraint.activate([stack.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 20), stack.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -20), stack.topAnchor.constraint(equalTo: document.topAnchor, constant: 22), stack.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -22), previewHeight])
        canvas.image = Retro.icon(.eye, size: 68); openButton.isEnabled = false
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { resizeWork?.cancel(); ticket?.cancel(); quickLook?.close() }
    override func layout() {
        super.layout()
        let isDocument = currentEntry.map { (!$0.isImage && !$0.isDirectory) || $0.isBrowsable } ?? false
        let preferred = isDocument ? max(280, bounds.height * 0.72) : max(160, (bounds.width - 40) * 0.82)
        let height = min(preferred, max(160, bounds.height - 90))
        if abs(previewHeight.constant - height) > 0.5 { previewHeight.constant = height }
        scheduleResolutionUpdate()
    }
    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties(); scheduleResolutionUpdate()
    }
    private var desiredPixels: Int {
        let points = max(max(0, bounds.width - 64), max(0, previewHeight.constant - 24))
        let pixels = points * (window?.backingScaleFactor ?? 2)
        return [768, 1536, 2560].first { CGFloat($0) >= pixels } ?? 2560
    }
    private func scheduleResolutionUpdate() {
        guard !loadingSuspended, !isHiddenOrHasHiddenAncestor, currentEntry?.isImage == true,
              desiredPixels > max(loadedPixelLimit, requestedPixels) else { return }
        resizeWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.refreshPreviewResolution() }
        resizeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
    }
    func refreshPreviewResolution() {
        guard !loadingSuspended, !isHiddenOrHasHiddenAncestor, let entry = currentEntry else { return }
        if entry.isBrowsable { loadFolderIfNeeded(entry); return }
        if !entry.isImage { loadDocumentIfNeeded(entry); return }
        let pixels = desiredPixels
        guard pixels > max(loadedPixelLimit, requestedPixels) else { return }
        loadPreview(pixels: pixels)
    }
    override func applyTheme() {
        super.applyTheme()
        if !canvas.isThumbnail { canvas.image = Retro.icon(currentEntry.map(Retro.iconKind(for:)) ?? .eye, size: 68) }
        canvas.needsDisplay = true
        documentText.applyTheme()
        folderContents.applyTheme()
    }
    @objc private func openFile() { onOpen?() }
    func suspendLoading(_ suspended: Bool) {
        loadingSuspended = suspended
        if suspended {
            cancelPreviewWork()
            closeQuickLook()
        } else { refreshPreviewResolution() }
    }
    private func cancelPreviewWork() {
        generation += 1; ticket?.cancel(); ticket = nil
        resizeWork?.cancel(); resizeWork = nil; requestedPixels = 0; documentLoading = false
        folderWatcher.stop()
        if currentEntry?.isBrowsable == true { documentReady = false }
    }
    private func closeQuickLook() {
        if let quickLook {
            quickLook.close(); quickLook.removeFromSuperview(); self.quickLook = nil; documentReady = false; canvas.isHidden = false
        }
    }
    func visibilityDidChange() {
        if isHiddenOrHasHiddenAncestor { cancelPreviewWork(); closeQuickLook() }
        else { refreshPreviewResolution() }
    }
    func setShowHidden(_ hidden: Bool) {
        guard folderShowHidden != hidden else { return }
        folderShowHidden = hidden
        if currentEntry?.isBrowsable == true { cancelPreviewWork(); refreshPreviewResolution() }
    }
    func closePreview() {
        cancelPreviewWork(); closeQuickLook(); documentText.show(nil); documentText.isHidden = true
        folderContents.show(nil); folderContents.isHidden = true
        documentReady = false; currentEntry = nil
    }
    func show(_ entries: [FileEntry], photoGroup: PhotoGroup? = nil, showHidden: Bool = false) {
        cancelPreviewWork(); closeQuickLook()
        documentReady = false; loadedPixelLimit = 0
        documentText.isHidden = true; documentText.show(nil); canvas.isHidden = false
        folderContents.isHidden = true; folderContents.show(nil); folderShowHidden = showHidden
        note.stringValue = "SPACE TO QUICK LOOK"
        contentScroll.contentView.scroll(to: .zero); contentScroll.reflectScrolledClipView(contentScroll.contentView)
        dimensions.stringValue = ""
        canvas.isThumbnail = false
        currentEntry = entries.count == 1 ? entries.first : nil
        needsLayout = true
        companions.isHidden = photoGroup?.companions.isEmpty != false || entries.count != 1
        if let photoGroup {
            companions.stringValue = "Companions: " + photoGroup.companions.map(\.name).joined(separator: ", ") + "\nFile actions apply to " + photoGroup.preview.name + "."
            companions.toolTip = companions.stringValue
        }
        guard let entry = currentEntry else {
            canvas.image = Retro.icon(entries.isEmpty ? .eye : .copy, size: 68)
            name.stringValue = entries.isEmpty ? "A closer look." : "\(entries.count) items selected"
            kind.stringValue = entries.isEmpty ? "Select a file to inspect it." : "Ready to copy or move."
            sizeValue.stringValue = entries.isEmpty ? "—" : ByteCountFormatter.string(fromByteCount: entries.filter { !$0.isDirectory }.reduce(0) { $0 + $1.size }, countStyle: .file)
            dateValue.stringValue = "—"; path.stringValue = ""; openButton.isEnabled = false
            return
        }
        name.stringValue = entry.name; kind.stringValue = entry.kind
        sizeValue.stringValue = entry.isDirectory ? "—" : ByteCountFormatter.string(fromByteCount: entry.size, countStyle: .file)
        dateValue.stringValue = entry.modified?.formatted(.dateTime.day().month(.abbreviated).year()) ?? "—"
        path.stringValue = entry.url.path
        openButton.title = entry.isBrowsable ? "Open folder" : "Open file"; openButton.isEnabled = true
        canvas.image = Retro.icon(Retro.iconKind(for: entry), size: 68)
        guard !entry.isDirectory || entry.isBrowsable else { return }
        dimensions.stringValue = entry.isBrowsable ? "Loading contents…" : "Loading preview…"
        if entry.isBrowsable { note.stringValue = "DOUBLE-CLICK TO REVEAL ITEMS" }
        if entry.isImage, let thumbnail = ThumbnailPipeline.shared.cached(entry, pixels: 320) {
            canvas.isThumbnail = true; canvas.image = thumbnail.image
        }
        refreshPreviewResolution()
    }
    private func loadFolderIfNeeded(_ entry: FileEntry) {
        guard !documentReady, !documentLoading else { return }
        documentLoading = true
        dimensions.stringValue = "Loading contents…"
        let token = generation, hidden = folderShowHidden
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.generation == token, !self.loadingSuspended, !self.isHiddenOrHasHiddenAncestor else { return }
            self.ticket = self.folders.request(entry.url, showHidden: hidden) { [weak self] result in
                guard let self, self.generation == token else { return }
                self.documentLoading = false; self.documentReady = true
                let resetScroll = self.folderContents.isHidden
                self.canvas.isHidden = true; self.folderContents.isHidden = false
                switch result {
                case .success(let snapshot):
                    self.folderContents.show(snapshot, showHidden: hidden, resetScroll: resetScroll)
                    let count = snapshot.items.count
                    self.dimensions.stringValue = snapshot.truncated ? "Showing \(count) items · open folder for all" : "\(count) item\(count == 1 ? "" : "s")" + (hidden ? " · hidden items included" : "")
                    self.folderWatcher.watch(entry.url) { [weak self] in
                        guard let self, self.currentEntry?.url == entry.url, !self.loadingSuspended, !self.isHiddenOrHasHiddenAncestor else { return }
                        self.cancelPreviewWork(); self.refreshPreviewResolution()
                    }
                case .failure(let error):
                    self.folderContents.show(nil, error: "Couldn’t read this folder.\nOpen the folder to try again.")
                    self.dimensions.stringValue = "Folder preview unavailable"
                    self.folderContents.toolTip = error.localizedDescription
                }
            }
        }
        resizeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: work)
    }
    private func loadDocumentIfNeeded(_ entry: FileEntry) {
        guard !entry.isDirectory, !documentReady, !documentLoading else { return }
        documentLoading = true
        let token = generation
        // Arrow-key browsing should not launch a preview service for every file
        // the selection passes over. No filesystem access happens in this delay.
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.generation == token, !self.loadingSuspended, !self.isHiddenOrHasHiddenAncestor else { return }
            if DocumentPreviewLoader.isText(entry) {
                self.ticket = self.documents.request(entry) { [weak self] document in
                    guard let self, self.generation == token else { return }
                    self.documentLoading = false; self.documentReady = true
                    guard let document else {
                        self.dimensions.stringValue = "Text preview unavailable · try Space"; return
                    }
                    self.canvas.isHidden = true; self.documentText.isHidden = false
                    self.documentText.show(document)
                    self.dimensions.stringValue = document.preview.truncated ? "Showing the beginning · open file for the rest" : (document.markdown == nil ? "Text preview" : "Markdown preview")
                }
            } else {
                guard let preview = QLPreviewView(frame: self.previewHost.bounds, style: .normal) else {
                    self.documentLoading = false; self.documentReady = true
                    self.dimensions.stringValue = "Preview unavailable · try Space"; return
                }
                preview.shouldCloseWithWindow = false; preview.autostarts = false
                self.previewHost.addSubview(preview); preview.pinEdges(to: self.previewHost)
                self.quickLook = preview; self.canvas.isHidden = true
                // Quick Look loads asynchronously in macOS, including PDF pages.
                preview.previewItem = entry.url as NSURL
                self.documentLoading = false; self.documentReady = true
                self.dimensions.stringValue = "Quick Look preview"
            }
        }
        resizeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: work)
    }
    private func loadPreview(pixels: Int) {
        guard let entry = currentEntry else { return }
        let token = generation
        ticket?.cancel(); requestedPixels = pixels
        // Keep the existing image on screen while a sharper, bounded preview loads.
        ticket = ThumbnailPipeline.shared.request(entry, pixels: pixels) { [weak self] thumbnail in
            guard let self, token == self.generation else { return }
            guard let thumbnail else { if !self.canvas.isThumbnail { self.dimensions.stringValue = "Preview unavailable · try Space" }; return }
            self.loadedPixelLimit = pixels
            self.canvas.isThumbnail = true; self.canvas.image = thumbnail.image
            self.dimensions.stringValue = thumbnail.detail
        }
    }
}
