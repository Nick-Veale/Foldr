import AppKit

enum DragNavigationDirection { case back, forward }

/// Native drag tracking asks NSApplication for a narrower event mask than the
/// normal window loop. Include navigation events only while a Foldr drag exists,
/// so side buttons and Options+ swipes don't sit queued until mouse-up.
@objc(FoldrApplication)
final class NavigationApplication: NSApplication {
    weak var fileDragNavigation: DragNavigationController?
    private var deferredDragEvents: [NSEvent] = []
    func finishFileDragNavigation(_ controller: DragNavigationController) {
        guard fileDragNavigation === controller else { return }
        fileDragNavigation = nil
        let events = deferredDragEvents; deferredDragEvents.removeAll()
        for event in events.reversed() { postEvent(event, atStart: true) }
    }
    override func nextEvent(matching mask: NSEvent.EventTypeMask, until expiration: Date?, inMode mode: RunLoop.Mode, dequeue flag: Bool) -> NSEvent? {
        guard flag, fileDragNavigation?.isActive == true else {
            return super.nextEvent(matching: mask, until: expiration, inMode: mode, dequeue: flag)
        }
        let navigationMask: NSEvent.EventTypeMask = [.otherMouseDown, .otherMouseUp, .swipe, .keyDown]
        while true {
            let requested = fileDragNavigation?.isActive == true ? mask.union(navigationMask) : mask
            guard let event = super.nextEvent(matching: requested, until: expiration, inMode: mode, dequeue: true) else { return nil }
            if fileDragNavigation?.handleNavigationEvent(event) == true { continue }
            if mask.contains(NSEvent.EventTypeMask(rawValue: 1 << event.type.rawValue)) { return event }
            // Leave unrelated input until the drag ends, as the original narrow
            // mask would. Never type into a terminal or invoke other file actions
            // just because we expanded the tracking mask for navigation.
            if fileDragNavigation?.isActive == true { deferredDragEvents.append(event) }
            else { super.sendEvent(event) }
        }
    }
}

@MainActor
final class DragNavigationController {
    weak var workspace: BrowserWindowController?
    private(set) var drag: PaneFileDrag?
    private(set) weak var pane: BrowserPaneController?
    var isActive: Bool { drag != nil }
    init(workspace: BrowserWindowController) { self.workspace = workspace }

    func begin(_ drag: PaneFileDrag) {
        end()
        self.drag = drag; pane = drag.source
        workspace?.activate(drag.source)
        (NSApp as? NavigationApplication)?.fileDragNavigation = self
    }
    func end() {
        workspace?.buttons.values.compactMap { $0 as? NavigationDropButton }.forEach { $0.endHover() }
        workspace?.allPanes.forEach { $0.fileDropSurface.clearDrag() }
        drag = nil; pane = nil
        (NSApp as? NavigationApplication)?.finishFileDragNavigation(self)
    }
    func hover(_ pane: BrowserPaneController, drag: PaneFileDrag) {
        guard self.drag?.source === drag.source, workspace?.activeTab.panes.contains(where: { $0 === pane }) == true else { return }
        if self.pane !== pane { cancelHover(); self.pane = pane; workspace?.activate(pane) }
    }
    func didSelectTab() {
        guard isActive, let workspace else { return }
        let point = pane?.fileDropSurface.lastDraggingLocation ?? workspace.window?.mouseLocationOutsideOfEventStream
        cancelHover()
        workspace.allPanes.forEach { $0.fileDropSurface.clearDrag() }
        pane = workspace.activePane
        // Keep the source/pasteboard alive in its hidden tab. Only navigation
        // and drop feedback follow the destination; switching never moves files.
        for destination in workspace.activeTab.panes {
            destination.fileDropSurface.requireMovement(after: point)
        }
    }
    private func cancelHover() {
        workspace?.buttons.values.compactMap { $0 as? NavigationDropButton }.forEach { $0.cancelHover() }
        workspace?.allPanes.forEach { $0.fileDropSurface.cancelFolderHover() }
    }
    func canNavigate(_ direction: DragNavigationDirection) -> Bool {
        guard isActive, let pane, pane.view.window != nil, !pane.view.isHiddenOrHasHiddenAncestor,
              workspace?.window?.attachedSheet == nil, !pane.isPerformingOperation, drag?.source.isPerformingOperation == false else { return false }
        return pane.canNavigateDuringDrag(direction)
    }
    func navigate(_ direction: DragNavigationDirection) {
        guard canNavigate(direction), let pane else { return }
        let point = pane.fileDropSurface.lastDraggingLocation
        cancelHover()
        // Clear stale drop feedback immediately while the new listing is loading.
        workspace?.allPanes.forEach { $0.fileDropSurface.clearDrag() }
        if direction == .back { pane.goBack() } else { pane.goForward() }
        pane.fileDropSurface.requireMovement(after: point)
    }
    @discardableResult func openFolder(_ folder: URL, in pane: BrowserPaneController, at point: NSPoint) -> Bool {
        guard let drag, workspace?.activeTab.panes.contains(where: { $0 === pane }) == true,
              pane.entries.contains(where: { $0.url == folder && $0.isBrowsable }),
              pane.canReceiveFileDrag(drag, into: folder, forNavigation: true) else { return false }
        cancelHover()
        workspace?.allPanes.forEach { $0.fileDropSurface.clearDrag() }
        self.pane = pane; workspace?.activate(pane)
        pane.navigate(folder)
        pane.fileDropSurface.requireMovement(after: point)
        return true
    }
    @discardableResult func handleNavigationEvent(_ event: NSEvent) -> Bool {
        guard isActive, let window = workspace?.window as? NavigationWindow,
              event.window == nil || event.window === window else { return false }
        switch event.type {
        case .otherMouseDown, .otherMouseUp:
            guard event.buttonNumber == 3 || event.buttonNumber == 4 else { return false }
            if event.type == .otherMouseUp { navigate(event.buttonNumber == 3 ? .back : .forward) }
            return true
        case .swipe:
            return window.handleNavigationSwipe(deltaX: event.deltaX, deltaY: event.deltaY, phase: event.phase, timestamp: event.timestamp)
        case .keyDown:
            let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
            guard window.attachedSheet == nil, let key = event.charactersIgnoringModifiers else { return false }
            if modifiers == .command {
                if key.count == 1, let number = Int(key), (1...9).contains(number) {
                    if !event.isARepeat { workspace?.selectTab(number: number) }
                    return true
                }
                if key == "[" || key == "]" {
                    if !event.isARepeat { navigate(key == "[" ? .back : .forward) }
                    return true
                }
            }
            if modifiers == [.command, .shift], ["[", "]", "{", "}"].contains(key) {
                if !event.isARepeat {
                    if key == "[" || key == "{" { workspace?.previousTab() } else { workspace?.nextTab() }
                }
                return true
            }
            return false
        default: return false
        }
    }
}

/// A navigation hover target, never a file-move destination. One dwell advances
/// one level; leaving and re-entering rearms it. Its timer also runs during drags.
final class NavigationDropButton: RetroButton {
    weak var workspace: BrowserWindowController?
    var direction: DragNavigationDirection = .back
    private var timer: Timer?
    private var enteredSequence: Int?
    private var payload: PaneFileDrag?
    private var payloadSequence: Int?
    static let hoverDelay: TimeInterval = 0.65
    var isHoverPending: Bool { timer != nil }

    func enableDragNavigation(workspace: BrowserWindowController, direction: DragNavigationDirection) {
        self.workspace = workspace; self.direction = direction
        registerForDraggedTypes([PaneFileDrag.pasteboardType])
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        enteredSequence = nil
        return draggingUpdated(sender)
    }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        if payloadSequence != sender.draggingSequenceNumber {
            payloadSequence = sender.draggingSequenceNumber; payload = workspace?.fileDrag(for: sender)
        }
        guard sender.draggingSourceOperationMask.contains(.move), let workspace,
              let payload, workspace.dragNavigation.drag?.source === payload.source,
              workspace.dragNavigation.canNavigate(direction) else { cancelHover(); return [] }
        if enteredSequence != sender.draggingSequenceNumber {
            enteredSequence = sender.draggingSequenceNumber
            isHighlighted = true; needsDisplay = true
            let timer = Timer(timeInterval: Self.hoverDelay, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.timer = nil; self.workspace?.dragNavigation.navigate(self.direction)
                }
            }
            self.timer = timer
            RunLoop.main.add(timer, forMode: .common)
            RunLoop.main.add(timer, forMode: .eventTracking)
        }
        return .move
    }
    func cancelHover() { timer?.invalidate(); timer = nil; isHighlighted = false; needsDisplay = true }
    func endHover() { cancelHover(); enteredSequence = nil; payload = nil; payloadSequence = nil }
    override func draggingExited(_ sender: NSDraggingInfo?) { endHover() }
    override func draggingEnded(_ sender: NSDraggingInfo) { endHover() }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { endHover(); return false }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool { endHover(); return false }
    override func concludeDragOperation(_ sender: NSDraggingInfo?) { endHover() }
}

extension BrowserWindowController {
    func fileDrag(for sender: NSDraggingInfo) -> PaneFileDrag? {
        guard let source = sender.draggingSource as? NSView else { return nil }
        return allPanes.first(where: { source === $0.table || source === $0.grid.collection })?.resolveFileDrag(sender.draggingPasteboard)
    }
    func navigate(_ direction: DragNavigationDirection) {
        if dragNavigation.isActive { dragNavigation.navigate(direction) }
        else if direction == .back { activePane.goBack() }
        else { activePane.goForward() }
    }
}
