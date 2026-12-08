import AppKit

/// Keeps the preferred drawer height while the file area absorbs window resizing.
final class TerminalSplitView: NSSplitView, NSSplitViewDelegate, Themeable {
    static let defaultHeight: CGFloat = 240
    static let minimumTerminalHeight: CGFloat = 140
    static let minimumBrowserHeight: CGFloat = 170
    let browser: NSView
    let terminal: TerminalPane
    private let preferences: UserDefaults
    private(set) var preferredTerminalHeight: CGFloat
    var shouldPersist: () -> Bool = { true }
    private var applyingLayout = false
    private var dragging = false

    init(browser: NSView, terminal: TerminalPane, preferences: UserDefaults = .standard) {
        self.browser = browser; self.terminal = terminal; self.preferences = preferences
        let saved = preferences.double(forKey: "terminal.height")
        preferredTerminalHeight = saved.isFinite && saved >= Self.minimumTerminalHeight ? saved : Self.defaultHeight
        super.init(frame: NSRect(x: 0, y: 0, width: 700, height: 600))
        isVertical = false; dividerStyle = .thin; delegate = self
        addArrangedSubview(browser); addArrangedSubview(terminal)
        terminal.isHidden = true; layoutPanes()
    }
    required init?(coder: NSCoder) { fatalError() }
    override var dividerThickness: CGFloat { terminal.isHidden ? 0 : 8 }
    private var resolvedHeight: CGFloat { min(preferredTerminalHeight, max(0, bounds.height - Self.minimumBrowserHeight - dividerThickness)) }
    var dividerRect: NSRect { NSRect(x: 0, y: browser.frame.maxY, width: bounds.width, height: dividerThickness) }
    func setTerminalHeight(_ height: CGFloat, persist: Bool = true) {
        guard height.isFinite else { return }
        preferredTerminalHeight = max(Self.minimumTerminalHeight, height); layoutPanes()
        if persist { saveHeight() }
    }
    func setTerminalHidden(_ hidden: Bool) { terminal.isHidden = hidden; layoutPanes() }
    private func saveHeight() { if shouldPersist() { preferences.set(preferredTerminalHeight, forKey: "terminal.height") } }
    private func layoutPanes() {
        guard subviews.count == 2 else { return }
        applyingLayout = true; defer { applyingLayout = false }
        let height = terminal.isHidden ? 0 : resolvedHeight
        let browserHeight = max(0, bounds.height - height - dividerThickness)
        // NSSplitView is flipped, so the first pane is above the drawer.
        browser.frame = NSRect(x: 0, y: 0, width: bounds.width, height: browserHeight)
        terminal.frame = NSRect(x: 0, y: browserHeight + dividerThickness, width: bounds.width,
                                height: terminal.isHidden ? preferredTerminalHeight : height)
        removeAllToolTips()
        if !terminal.isHidden { addToolTip(dividerRect, owner: self, userData: nil) }
        window?.invalidateCursorRects(for: self); needsDisplay = true
    }
    override func drawDivider(in rect: NSRect) {
        guard !terminal.isHidden else { return }
        Retro.panel.setFill(); rect.fill()
        Retro.line.setFill(); NSRect(x: 0, y: floor(rect.midY), width: rect.width, height: 1).fill()
        Retro.muted.setFill()
        for offset in [-6, 0, 6] { NSRect(x: floor(rect.midX) + CGFloat(offset), y: floor(rect.midY) - 1, width: 3, height: 3).fill() }
    }
    @objc func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String {
        "Drag to resize the terminal · double-click to reset"
    }
    override func mouseDown(with event: NSEvent) {
        if !terminal.isHidden, event.clickCount == 2, dividerRect.insetBy(dx: 0, dy: -3).contains(convert(event.locationInWindow, from: nil)) {
            setTerminalHeight(Self.defaultHeight); return
        }
        dragging = true; super.mouseDown(with: event); dragging = false
        if !terminal.isHidden { saveHeight() }
    }
    func applyTheme() { needsDisplay = true }
    func splitView(_ splitView: NSSplitView, canCollapseSubview subview: NSView) -> Bool { false }
    func splitView(_ splitView: NSSplitView, constrainMinCoordinate proposed: CGFloat, ofSubviewAt index: Int) -> CGFloat {
        max(proposed, min(Self.minimumBrowserHeight, bounds.height - dividerThickness))
    }
    func splitView(_ splitView: NSSplitView, constrainMaxCoordinate proposed: CGFloat, ofSubviewAt index: Int) -> CGFloat {
        min(proposed, max(Self.minimumBrowserHeight, bounds.height - Self.minimumTerminalHeight - dividerThickness))
    }
    func splitView(_ splitView: NSSplitView, resizeSubviewsWithOldSize oldSize: NSSize) { layoutPanes() }
    func splitViewDidResizeSubviews(_ notification: Notification) {
        guard !applyingLayout, !terminal.isHidden else { return }
        if abs(terminal.frame.height - resolvedHeight) > 0.5 {
            preferredTerminalHeight = max(Self.minimumTerminalHeight, terminal.frame.height)
            if !dragging { saveHeight() }
        }
    }
}
