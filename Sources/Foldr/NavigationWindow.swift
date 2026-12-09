import AppKit

final class NavigationWindow: NSWindow {
    var onNewTab: (() -> Void)?
    var onNewPane: (() -> Void)?
    var onSelectTab: ((Int) -> Void)?
    var onMouseFocus: ((NSPoint) -> Void)?
    var onResponderFocus: ((NSView) -> Void)?
    override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        let accepted = super.makeFirstResponder(responder)
        if accepted, let view = responder as? NSView { onResponderFocus?(view) }
        return accepted
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .control, .shift, .option])
        if attachedSheet == nil {
            if modifiers == .command, let key = event.charactersIgnoringModifiers,
               key.count == 1, let number = Int(key), (1...9).contains(number) {
                onSelectTab?(number); return true
            }
            if modifiers == .command, event.charactersIgnoringModifiers?.lowercased() == "t" { onNewTab?(); return true }
            if modifiers == .control, event.keyCode == 37 { onNewPane?(); return true }
        }
        return super.performKeyEquivalent(with: event)
    }
    var onBack: (() -> Void)?
    var onForward: (() -> Void)?
    private var swipeInProgress = false
    private var lastSwipeTime: TimeInterval = -.infinity
    private var lastSwipeDirection = 0
    @discardableResult
    func handleNavigationSwipe(deltaX: CGFloat, deltaY: CGFloat, phase: NSEvent.Phase, timestamp: TimeInterval) -> Bool {
        guard attachedSheet == nil else { return false }
        if phase.contains(.cancelled) { swipeInProgress = false; return true }
        if phase.contains(.ended), swipeInProgress { swipeInProgress = false; return true }
        guard abs(deltaX) > abs(deltaY), deltaX != 0 else { return false }
        let direction = deltaX > 0 ? -1 : 1
        let isEnd = phase.contains(.ended)
        if isEnd && swipeInProgress { swipeInProgress = false; return true }
        if swipeInProgress && !phase.contains(.began) { return true }
        // Options+ may deliver a began/ended pair or a single discrete swipe.
        if direction == lastSwipeDirection && timestamp - lastSwipeTime < 0.06 { return true }
        swipeInProgress = !phase.isEmpty && !isEnd
        lastSwipeTime = timestamp; lastSwipeDirection = direction
        if direction < 0 { onBack?() } else { onForward?() }
        return true
    }
    override func sendEvent(_ event: NSEvent) {
        if [.leftMouseDown, .rightMouseDown, .otherMouseDown].contains(event.type) { onMouseFocus?(event.locationInWindow) }
        if event.type == .swipe, handleNavigationSwipe(deltaX: event.deltaX, deltaY: event.deltaY, phase: event.phase, timestamp: event.timestamp) { return }
        // AppKit numbers left/right/middle as 0/1/2, then back/forward as 3/4.
        // Handle at the window so side buttons work over lists, previews and chrome.
        if attachedSheet == nil, event.type == .otherMouseDown || event.type == .otherMouseUp,
           event.buttonNumber == 3 || event.buttonNumber == 4 {
            if event.type == .otherMouseUp {
                if event.buttonNumber == 3 { onBack?() } else { onForward?() }
            }
            return
        }
        super.sendEvent(event)
    }
    override func swipe(with event: NSEvent) {
        if !handleNavigationSwipe(deltaX: event.deltaX, deltaY: event.deltaY, phase: event.phase, timestamp: event.timestamp) { super.swipe(with: event) }
    }
}
