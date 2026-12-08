import AppKit
import ImageIO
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
    let contentScroll = NSScrollView()
    private var previewHeight: NSLayoutConstraint!
    private var resizeWork: DispatchWorkItem?
    private var requestedPixels = 0
    private(set) var loadedPixelLimit = 0
    var previewSize: NSSize { canvas.bounds.size }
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
    var previewedURL: URL? { currentEntry?.url }
    var onOpen: (() -> Void)?
    private lazy var openButton = RetroButton("Open file", target: self, action: #selector(openFile))

    override init(role: ThemeRole = .paper) {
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
        stack.addArrangedSubview(canvas); stack.setCustomSpacing(18, after: canvas)
        name.maximumNumberOfLines = 3; name.lineBreakMode = .byWordWrapping
        stack.addArrangedSubview(name); stack.addArrangedSubview(kind)
        companions.maximumNumberOfLines = 4; companions.lineBreakMode = .byWordWrapping; companions.isHidden = true
        stack.addArrangedSubview(companions)
        let line = Retro.divider(); stack.addArrangedSubview(line); line.heightAnchor.constraint(equalToConstant: 1).isActive = true
        for (label, value) in [("Size", sizeValue), ("Modified", dateValue)] {
            let row = NSStackView(views: [Retro.label(label, size: 10, color: .muted), value]); row.distribution = .equalSpacing
            stack.addArrangedSubview(row); row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        stack.addArrangedSubview(dimensions)
        stack.addArrangedSubview(Retro.label("LOCATION", size: 9, bold: true, color: .muted))
        path.maximumNumberOfLines = 5; path.lineBreakMode = .byCharWrapping; path.isSelectable = true
        stack.addArrangedSubview(path); stack.setCustomSpacing(20, after: path)
        stack.addArrangedSubview(openButton); stack.addArrangedSubview(note)
        for view in [canvas, name, kind, companions, line, path, openButton] { view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        previewHeight = canvas.heightAnchor.constraint(equalToConstant: 175)
        NSLayoutConstraint.activate([stack.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 20), stack.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -20), stack.topAnchor.constraint(equalTo: document.topAnchor, constant: 22), stack.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -22), previewHeight])
        canvas.image = Retro.icon(.eye, size: 68); openButton.isEnabled = false
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { resizeWork?.cancel() }
    override func layout() {
        super.layout()
        let height = min(max(160, (bounds.width - 40) * 0.82), max(160, bounds.height - 90))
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
        guard !loadingSuspended, !isHiddenOrHasHiddenAncestor, currentEntry?.isImage == true else { return }
        let pixels = desiredPixels
        guard pixels > max(loadedPixelLimit, requestedPixels) else { return }
        loadPreview(pixels: pixels)
    }
    override func applyTheme() {
        super.applyTheme()
        if !canvas.isThumbnail { canvas.image = Retro.icon(currentEntry.map(Retro.iconKind(for:)) ?? .eye, size: 68) }
        canvas.needsDisplay = true
    }
    @objc private func openFile() { onOpen?() }
    func suspendLoading(_ suspended: Bool) {
        loadingSuspended = suspended
        if suspended {
            generation += 1; ticket?.cancel(); ticket = nil
            resizeWork?.cancel(); resizeWork = nil; requestedPixels = 0
        } else { refreshPreviewResolution() }
    }
    func show(_ entries: [FileEntry], photoGroup: PhotoGroup? = nil) {
        generation += 1
        ticket?.cancel(); ticket = nil
        resizeWork?.cancel(); resizeWork = nil; requestedPixels = 0; loadedPixelLimit = 0
        contentScroll.contentView.scroll(to: .zero); contentScroll.reflectScrolledClipView(contentScroll.contentView)
        dimensions.stringValue = ""
        canvas.isThumbnail = false
        currentEntry = entries.count == 1 ? entries.first : nil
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
        guard entry.isImage else { return }
        dimensions.stringValue = "Loading preview…"
        if let thumbnail = ThumbnailPipeline.shared.cached(entry, pixels: 320) {
            canvas.isThumbnail = true; canvas.image = thumbnail.image
        }
        refreshPreviewResolution()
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
