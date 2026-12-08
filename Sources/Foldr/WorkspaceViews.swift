import AppKit

private final class PaneFocusLine: Surface {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

final class PaneSurface: Surface {
    private let focusLine = PaneFocusLine(role: .accent)
    private weak var content: NSView?
    var showsActiveBorder = false { didSet { focusLine.isHidden = !showsActiveBorder } }
    func install(_ content: NSView) {
        self.content = content; addSubview(content); content.frame = bounds
        content.autoresizingMask = [.width, .height]
        addSubview(focusLine, positioned: .above, relativeTo: content); focusLine.isHidden = true
    }
    override func layout() {
        super.layout()
        content?.frame = bounds
        focusLine.frame = NSRect(x: 0, y: bounds.height - 2, width: bounds.width, height: 2)
    }
}

final class BrowserPaneSplitView: NSSplitView, NSSplitViewDelegate, Themeable {
    static let minimumPaneWidth: CGFloat = 320
    override init(frame: NSRect) {
        super.init(frame: frame); isVertical = true; dividerStyle = .thin; delegate = self
    }
    required init?(coder: NSCoder) { fatalError() }
    override var dividerThickness: CGFloat { 8 }
    func equalize() {
        guard !arrangedSubviews.isEmpty else { return }
        let width = max(0, (bounds.width - CGFloat(arrangedSubviews.count - 1) * dividerThickness) / CGFloat(arrangedSubviews.count))
        for (index, view) in arrangedSubviews.enumerated() { view.frame = NSRect(x: CGFloat(index) * (width + dividerThickness), y: 0, width: width, height: bounds.height) }
    }
    override func drawDivider(in rect: NSRect) {
        Retro.panel.setFill(); rect.fill(); Retro.line.setFill()
        NSRect(x: floor(rect.midX), y: 0, width: 1, height: rect.height).fill()
        Retro.muted.setFill()
        for offset in [-6, 0, 6] { NSRect(x: floor(rect.midX) - 1, y: floor(rect.midY) + CGFloat(offset), width: 3, height: 3).fill() }
    }
    func splitView(_ splitView: NSSplitView, resizeSubviewsWithOldSize oldSize: NSSize) {
        let views = arrangedSubviews
        guard !views.isEmpty else { return }
        let usable = max(0, bounds.width - CGFloat(views.count - 1) * dividerThickness)
        let minimum = min(Self.minimumPaneWidth, usable / CGFloat(views.count))
        let extra = max(0, usable - minimum * CGFloat(views.count))
        let weights = views.map { max(0, $0.frame.width - minimum) }
        let total = weights.reduce(0, +)
        var x: CGFloat = 0
        for (index, view) in views.enumerated() {
            let fraction = total > 0 ? weights[index] / total : 1 / CGFloat(views.count)
            let width = index == views.count - 1 ? max(0, bounds.width - x) : minimum + extra * fraction
            view.frame = NSRect(x: x, y: 0, width: width, height: bounds.height)
            x += width + dividerThickness
        }
    }
    func applyTheme() { needsDisplay = true }
    func splitView(_ splitView: NSSplitView, canCollapseSubview subview: NSView) -> Bool { false }
    func splitView(_ splitView: NSSplitView, constrainMinCoordinate proposed: CGFloat, ofSubviewAt index: Int) -> CGFloat {
        max(proposed, arrangedSubviews[index].frame.minX + Self.minimumPaneWidth)
    }
    func splitView(_ splitView: NSSplitView, constrainMaxCoordinate proposed: CGFloat, ofSubviewAt index: Int) -> CGFloat {
        min(proposed, arrangedSubviews[index + 1].frame.maxX - Self.minimumPaneWidth - dividerThickness)
    }
}

/// The document is sized directly so narrow windows scroll instead of compressing panes.
final class WorkspaceScrollView: NSScrollView {
    var minimumDocumentWidth: CGFloat = 320 { didSet { sizeDocument() } }
    private var sizingDocument = false
    override func tile() { super.tile(); sizeDocument() }
    override func layout() { super.layout(); sizeDocument() }
    func sizeDocument() {
        guard !sizingDocument, let documentView else { return }
        sizingDocument = true; defer { sizingDocument = false }
        let size = NSSize(width: max(minimumDocumentWidth, contentSize.width), height: max(1, contentSize.height))
        if documentView.frame.size != size { documentView.setFrameSize(size) }
    }
}

@MainActor
final class WorkspaceTab {
    let id = UUID()
    let view = WorkspaceScrollView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
    let split = BrowserPaneSplitView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
    private(set) var panes: [BrowserPaneController] = []
    var activePane: BrowserPaneController
    init(pane: BrowserPaneController) {
        activePane = pane
        view.hasHorizontalScroller = true; view.hasVerticalScroller = false; view.autohidesScrollers = true
        view.borderType = .noBorder; view.drawsBackground = false
        view.documentView = split; view.sizeDocument()
        insert(pane, after: nil)
    }
    func insert(_ pane: BrowserPaneController, after previous: BrowserPaneController?) {
        let index = previous.flatMap { old in panes.firstIndex { $0 === old } }.map { $0 + 1 } ?? panes.count
        panes.insert(pane, at: index); split.insertArrangedSubview(pane.view, at: index)
        updateLayout(); activePane = pane
    }
    func remove(_ pane: BrowserPaneController) {
        guard let index = panes.firstIndex(where: { $0 === pane }) else { return }
        panes.remove(at: index); split.removeArrangedSubview(pane.view); pane.view.removeFromSuperview()
        if activePane === pane, !panes.isEmpty { activePane = panes[min(index, panes.count - 1)] }
        updateLayout()
    }
    private func updateLayout() {
        view.minimumDocumentWidth = CGFloat(panes.count) * BrowserPaneSplitView.minimumPaneWidth + CGFloat(max(0, panes.count - 1)) * split.dividerThickness
        view.sizeDocument(); split.equalize()
        if view.window != nil { view.layoutSubtreeIfNeeded() }
        for pane in panes { pane.setMultiplePanes(panes.count > 1) }
    }
    func revealActivePane() { split.scrollToVisible(activePane.view.frame) }
}

final class WorkspaceTabButton: Surface {
    let select = RetroButton("", target: nil, action: #selector(selectTab))
    let closeButton = RetroButton("×", target: nil, action: #selector(closeTab))
    var onSelect: (() -> Void)?
    var onClose: (() -> Void)?
    override init(role: ThemeRole = .panel) {
        super.init(role: role)
        select.target = self; closeButton.target = self
        closeButton.toolTip = "Close tab (⌘W)"; closeButton.setAccessibilityLabel("Close tab")
        addSubview(select); addSubview(closeButton)
        for view in [select, closeButton] { view.translatesAutoresizingMaskIntoConstraints = false }
        NSLayoutConstraint.activate([select.leadingAnchor.constraint(equalTo: leadingAnchor), select.topAnchor.constraint(equalTo: topAnchor), select.bottomAnchor.constraint(equalTo: bottomAnchor), select.trailingAnchor.constraint(equalTo: closeButton.leadingAnchor, constant: -3), closeButton.widthAnchor.constraint(equalToConstant: 27), closeButton.trailingAnchor.constraint(equalTo: trailingAnchor), closeButton.topAnchor.constraint(equalTo: topAnchor), closeButton.bottomAnchor.constraint(equalTo: bottomAnchor), widthAnchor.constraint(equalToConstant: 190), heightAnchor.constraint(equalToConstant: 28)])
    }
    required init?(coder: NSCoder) { fatalError() }
    func update(title: String, path: String, selected: Bool) {
        select.title = title.count > 19 ? String(title.prefix(18)) + "…" : title
        select.toolTip = path; select.setAccessibilityLabel(title)
        select.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        select.state = selected ? .on : .off; closeButton.state = selected ? .on : .off
    }
    @objc private func selectTab() { onSelect?() }
    @objc private func closeTab() { onClose?() }
}
