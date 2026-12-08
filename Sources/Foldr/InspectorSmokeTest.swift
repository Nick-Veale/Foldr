import AppKit
import FoldrCore

@MainActor
func runInspectorSmokeTest(_ browser: BrowserWindowController) async throws {
    func check(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        if !condition() { throw SmokeFailure.failed(message) }
    }
    func near(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) < 1 }
    let domain = "FoldrInspectorTest-\(UUID().uuidString)"
    let preferences = UserDefaults(suiteName: domain)!
    defer { preferences.removePersistentDomain(forName: domain) }
    let split = InspectorSplitView(browser: NSView(), inspector: PreviewPane(), preferences: preferences)
    split.setFrameSize(NSSize(width: 1100, height: 640))
    split.setInspectorWidth(620)
    try check(near(split.inspector.frame.width, 620) && near(split.browser.frame.width, 472), "Widening inspector gives space back from browser")
    split.setFrameSize(NSSize(width: 900, height: 640))
    try check(near(split.browser.frame.width, 400) && near(split.inspector.frame.width, 492), "Narrow window preserves usable file area")
    try check(near(split.preferredInspectorWidth, 620), "Window resize preserves chosen width")
    split.setFrameSize(NSSize(width: 1100, height: 640))
    try check(near(split.inspector.frame.width, 620), "Larger window restores preferred preview width")
    split.setInspectorHidden(true)
    try check(near(split.browser.frame.width, 1100) && split.dividerThickness == 0, "Hiding inspector reclaims its full width and divider")
    split.setInspectorHidden(false)
    try check(near(split.inspector.frame.width, 620), "Showing inspector restores its width")
    // NSSplitView applies the same constraints to setPosition as a divider drag.
    split.setPosition(0, ofDividerAt: 0)
    try check(split.browser.frame.width >= 400, "Native divider cannot squeeze the file area below its minimum")
    split.setPosition(1099, ofDividerAt: 0)
    try check(split.inspector.frame.width >= 240, "Native divider cannot squeeze the inspector below its minimum")
    split.setInspectorWidth(560)
    let restored = InspectorSplitView(browser: NSView(), inspector: PreviewPane(), preferences: preferences)
    try check(near(restored.preferredInspectorWidth, 560), "Inspector width survives relaunch")
    let point = NSPoint(x: split.dividerRect.midX, y: split.dividerRect.midY)
    let doubleClick = NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 2, pressure: 1)!
    split.mouseDown(with: doubleClick)
    try check(near(split.inspector.frame.width, InspectorSplitView.defaultWidth), "Double-click resets inspector width")

    let original = browser.inspectorSplit.preferredInspectorWidth
    defer { browser.inspectorSplit.setInspectorWidth(original, persist: false) }
    browser.inspectorSplit.setInspectorWidth(254, persist: false)
    browser.window?.contentView?.layoutSubtreeIfNeeded()
    let small = browser.inspector.previewSize
    let selected = browser.selectedEntries
    browser.inspectorSplit.setInspectorWidth(600, persist: false)
    browser.window?.contentView?.layoutSubtreeIfNeeded()
    try check(browser.inspector.previewSize.width > small.width && browser.inspector.previewSize.height > small.height, "Preview image area grows with the inspector")
    try check(browser.selectedEntries == selected, "Resizing preserves file selection")
    try check(browser.inspector.contentScroll.documentView!.frame.height >= browser.inspector.previewSize.height, "Inspector details stay inside scrollable content")
    browser.toggleInspector(); browser.toggleInspector()
    try check(near(browser.inspectorSplit.preferredInspectorWidth, 600), "Inspector toggle preserves resized width")
    print("INSPECTOR CHECK PASSED: native divider constraints, growing image canvas, scrollable details, hide/show, double-click reset, persisted width and window-resize recovery.")
}
