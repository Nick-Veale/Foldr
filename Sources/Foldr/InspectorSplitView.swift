import AppKit

/// The browser absorbs window resizes; the inspector remembers the width chosen
/// by the user, even when a smaller window temporarily limits that width.
final class InspectorSplitView: NSSplitView, NSSplitViewDelegate, Themeable {
    static let defaultWidth: CGFloat = 254
    static let minimumInspectorWidth: CGFloat = 240
    static let minimumBrowserWidth: CGFloat = 400
    let browser: NSView
    let inspector: PreviewPane
    private let preferences: UserDefaults
    private(set) var preferredInspectorWidth: CGFloat
    var shouldPersist: () -> Bool = { true }
    private var applyingLayout = false
    private var dragging = false

    init(browser: NSView, inspector: PreviewPane, preferences: UserDefaults = .standard) {
        self.browser = browser; self.inspector = inspector; self.preferences = preferences
        let saved = preferences.double(forKey: "inspector.width")
        preferredInspectorWidth = saved.isFinite && saved >= Self.minimumInspectorWidth ? saved : Self.defaultWidth
        super.init(frame: NSRect(x: 0, y: 0, width: 900, height: 600))
        isVertical = true; dividerStyle = .thin; delegate = self
        addArrangedSubview(browser); addArrangedSubview(inspector)
        setHoldingPriority(.init(249), forSubviewAt: 0); setHoldingPriority(.init(251), forSubviewAt: 1)
        layoutPanes()
    }
    required init?(coder: NSCoder) { fatalError() }
    override var dividerThickness: CGFloat { inspector.isHidden ? 0 : 8 }
    private var maximumInspectorWidth: CGFloat { max(0, bounds.width - Self.minimumBrowserWidth - dividerThickness) }
    private var resolvedWidth: CGFloat { min(preferredInspectorWidth, maximumInspectorWidth) }
    var dividerRect: NSRect {
        NSRect(x: browser.frame.maxX, y: 0, width: dividerThickness, height: bounds.height)
    }
    func setInspectorWidth(_ width: CGFloat, persist: Bool = true) {
        guard width.isFinite else { return }
        preferredInspectorWidth = max(Self.minimumInspectorWidth, width)
        layoutPanes()
        if persist { saveWidth() }
    }
    func setInspectorHidden(_ hidden: Bool) {
        inspector.isHidden = hidden; layoutPanes()
        if !hidden { inspector.refreshPreviewResolution() }
    }
    private func saveWidth() {
        if shouldPersist() { preferences.set(preferredInspectorWidth, forKey: "inspector.width") }
    }
    private func layoutPanes() {
        guard subviews.count == 2 else { return }
        applyingLayout = true
        defer { applyingLayout = false }
        let width = inspector.isHidden ? 0 : resolvedWidth
        let browserWidth = max(0, bounds.width - width - dividerThickness)
        browser.frame = NSRect(x: 0, y: 0, width: browserWidth, height: bounds.height)
        // Retain the inspector's layout while hidden; it consumes no browser space.
        inspector.frame = NSRect(x: browserWidth + dividerThickness, y: 0,
                                 width: inspector.isHidden ? preferredInspectorWidth : width, height: bounds.height)
        removeAllToolTips()
        if !inspector.isHidden { addToolTip(dividerRect, owner: self, userData: nil) }
        window?.invalidateCursorRects(for: self)
        needsDisplay = true
    }
    override func drawDivider(in rect: NSRect) {
        guard !inspector.isHidden else { return }
        Retro.panel.setFill(); rect.fill()
        Retro.line.setFill(); NSRect(x: floor(rect.midX), y: rect.minY, width: 1, height: rect.height).fill()
        Retro.ink.setFill()
        for offset in [-6, 0, 6] { NSRect(x: floor(rect.midX) - 1, y: floor(rect.midY) + CGFloat(offset), width: 3, height: 3).fill() }
    }
    @objc func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String {
        "Drag to resize the preview · double-click to reset"
    }
    override func mouseDown(with event: NSEvent) {
        if !inspector.isHidden, event.clickCount == 2, dividerRect.insetBy(dx: -3, dy: 0).contains(convert(event.locationInWindow, from: nil)) {
            setInspectorWidth(Self.defaultWidth); return
        }
        dragging = true
        super.mouseDown(with: event)
        dragging = false
        if !inspector.isHidden { saveWidth(); inspector.refreshPreviewResolution() }
    }
    func applyTheme() { needsDisplay = true }
    func splitView(_ splitView: NSSplitView, canCollapseSubview subview: NSView) -> Bool { false }
    func splitView(_ splitView: NSSplitView, constrainMinCoordinate proposedMinimumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        max(proposedMinimumPosition, min(Self.minimumBrowserWidth, bounds.width - dividerThickness))
    }
    func splitView(_ splitView: NSSplitView, constrainMaxCoordinate proposedMaximumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        min(proposedMaximumPosition, max(Self.minimumBrowserWidth, bounds.width - Self.minimumInspectorWidth - dividerThickness))
    }
    func splitView(_ splitView: NSSplitView, resizeSubviewsWithOldSize oldSize: NSSize) { layoutPanes() }
    func splitViewDidResizeSubviews(_ notification: Notification) {
        guard !applyingLayout, !inspector.isHidden else { return }
        let actual = inspector.frame.width
        if abs(actual - resolvedWidth) > 0.5 {
            preferredInspectorWidth = max(Self.minimumInspectorWidth, actual)
            if !dragging { saveWidth() }
        }
    }
}
