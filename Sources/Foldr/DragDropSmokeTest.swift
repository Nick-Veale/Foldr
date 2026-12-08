import AppKit
import FoldrCore

@MainActor
private final class FixtureDrag: NSObject, @preconcurrency NSDraggingInfo {
    var draggingDestinationWindow: NSWindow?
    var draggingSourceOperationMask: NSDragOperation = .move
    var draggingLocation = NSPoint.zero
    var draggedImageLocation = NSPoint.zero
    var draggedImage: NSImage? { nil }
    let draggingPasteboard = NSPasteboard.withUniqueName()
    var draggingSource: Any?
    let draggingSequenceNumber = Int.random(in: 1...Int.max)
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 0
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func resetSpringLoading() {}
    func slideDraggedImage(to screenPoint: NSPoint) {}
    func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions, for view: NSView?, classes classArray: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any], using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
}

@MainActor
func runDragDropSmokeTest(_ workspace: BrowserWindowController) async throws {
    func check(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        if !condition() { throw SmokeFailure.failed(message) }
    }
    func until(_ message: String, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(10)
        while !condition() {
            if Date() > deadline { throw SmokeFailure.failed("Timed out: \(message)") }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("FoldrDrag-\(UUID().uuidString)")
    try fm.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: root) }
    let originalTab = workspace.activeTab!
    workspace.newTab()
    let testTab = workspace.activeTab!, source = workspace.activePane!
    workspace.newPane()
    let destination = workspace.activePane!
    defer { workspace.selectTab(originalTab); workspace.closeTab(testTab) }
    let clipboardRevision = NSPasteboard.general.changeCount

    for mode in [FileViewMode.list, .tiles, .photos] {
        let from = try FileSystem.createFolder(named: "Source-\(mode.rawValue)", in: root)
        let to = try FileSystem.createFolder(named: "Destination-\(mode.rawValue)", in: root)
        for name in ["a.jpg", "a.raf", "b.hif", "b.raf"] { try Data("fixture \(name)".utf8).write(to: from.appendingPathComponent(name)) }
        source.setViewMode(mode, persist: false); destination.setViewMode(mode, persist: false)
        source.navigate(from); destination.navigate(to)
        try await until("drag fixtures") { !source.isLoading && !destination.isLoading && source.currentDirectory == from && destination.currentDirectory == to }
        workspace.window?.contentView?.layoutSubtreeIfNeeded()
        let rows = IndexSet(source.entries.indices.filter { ["a.jpg", "b.hif"].contains(source.entries[$0].name) })
        source.table.selectRowIndexes(rows, byExtendingSelection: false)
        let drag = FixtureDrag(); drag.draggingSource = mode == .list ? source.table : source.grid.collection
        drag.draggingDestinationWindow = workspace.window
        let writers = rows.compactMap { row in mode == .list ? source.tableView(source.table, pasteboardWriterForRow: row) : source.grid.collectionView(source.grid.collection, pasteboardWriterForItemAt: IndexPath(item: row, section: 0)) }
        try check(writers.count == 2 && drag.draggingPasteboard.writeObjects(writers), "Native list/tile drag writers supply the selected files")
        defer { drag.draggingPasteboard.releaseGlobally() }
        let payload = source.resolveFileDrag(drag.draggingPasteboard)!
        try check(!source.canReceiveFileDrag(payload), "Same-pane drop is rejected")
        // Changing selection must not change what the drag contains.
        source.table.deselectAll(nil)
        try check(payload.entries.map(\.name).sorted() == ["a.jpg", "b.hif"], "Drag freezes displayed files, excluding RAW companions")
        let area = destination.fileDropSurface
        try check(area.registeredDraggedTypes.contains(PaneFileDrag.pasteboardType), "File area accepts internal drags")
        let point = area.convert(NSPoint(x: area.bounds.midX, y: area.bounds.midY), to: area.superview)
        var receiver = area.hitTest(point)
        while let view = receiver, !view.registeredDraggedTypes.contains(PaneFileDrag.pasteboardType) { receiver = view.superview }
        try check(receiver === area, "Empty list/grid hit testing reaches pane drop surface")
        try check(area.draggingEntered(drag) == .move && area.isDropHighlighted, "Valid destination highlights")
        area.draggingExited(drag)
        try check(!area.isDropHighlighted && FileSystem.exists(from.appendingPathComponent("a.jpg")), "Cancel leaves files intact and clears highlight")
        try check(area.draggingEntered(drag) == .move && area.prepareForDragOperation(drag), "Drop validates again")
        if CommandLine.arguments.contains("--native-drag") {
            area.draggingExited(drag)
            source.table.selectRowIndexes(rows, byExtendingSelection: false)
            try await exerciseNativeFileDrag(source: source, destination: destination, firstRow: rows.first!)
        } else {
            try check(area.performDragOperation(drag), "Drop starts move")
            try check(!area.isDropHighlighted && source.isPerformingOperation && destination.isPerformingOperation, "Both panes are protected until move finishes")
            try check(!source.canReceiveFileDrag(payload) && source.fileDragWriter(for: 0) == nil, "Busy panes cannot start another move")
        }
        try await until("both listings refresh after move") {
            !source.isPerformingOperation && !destination.isPerformingOperation && !source.isLoading && !destination.isLoading &&
            destination.entries.map(\.name).sorted() == ["a.jpg", "b.hif"] && !source.entries.contains(where: { $0.name == "a.jpg" || $0.name == "b.hif" })
        }
        try check(destination.selectedEntries.map(\.name).sorted() == ["a.jpg", "b.hif"], "Moved files selected at destination")
        try check(FileSystem.exists(from.appendingPathComponent("a.raf")) && FileSystem.exists(from.appendingPathComponent("b.raf")), "RAW companions stay in source")
        let contents = try String(contentsOf: to.appendingPathComponent("a.jpg"), encoding: .utf8)
        try check(contents == "fixture a.jpg", "Moved bytes preserved")
        source.navigate(to)
        try await until("same directory") { !source.isLoading && source.currentDirectory == to }
        let writer = source.fileDragWriter(for: 0)!
        let same = FixtureDrag(); same.draggingPasteboard.writeObjects([writer]); same.draggingSource = source.table
        try check(area.draggingEntered(same).isEmpty && !area.isDropHighlighted, "Same-directory drop is rejected")
        area.draggingExited(same); same.draggingPasteboard.releaseGlobally()
        drag.draggingSource = NSView()
        try check(area.draggingEntered(drag).isEmpty, "Unknown drag source is rejected")
        area.draggingExited(drag)
    }
    try check(NSPasteboard.general.changeCount == clipboardRevision, "Dragging never changes the clipboard")
    print("DRAG DROP UI PASSED: List, Tiles, Photos, multi-selection, empty panes, cancellation, source identity, busy/same-directory rejection, refresh, and clipboard preservation")
}

/// Opt-in WindowServer drag verification. Uses only disposable fixtures and
/// restores the pointer; ordinary smoke checks don't inject global mouse events.
@MainActor
private func exerciseNativeFileDrag(source: BrowserPaneController, destination: BrowserPaneController, firstRow: Int) async throws {
    guard CGPreflightPostEventAccess(), let window = source.window else { throw SmokeFailure.failed("Native mouse check requires Accessibility permission for the test runner") }
    source.workspace?.activate(source)
    NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil)
    window.contentView?.layoutSubtreeIfNeeded()
    try await Task.sleep(nanoseconds: 200_000_000)
    let start: NSPoint
    if source.isGrid, let tile = source.grid.collection.item(at: IndexPath(item: firstRow, section: 0)) {
        start = tile.view.convert(NSPoint(x: tile.view.bounds.midX, y: tile.view.bounds.midY), to: nil)
    } else {
        let rect = source.table.rect(ofRow: firstRow)
        start = source.table.convert(NSPoint(x: 70, y: rect.midY), to: nil)
    }
    let area = destination.fileDropSurface
    let end = area.convert(NSPoint(x: area.bounds.midX, y: area.bounds.height * 0.3), to: nil)
    let screenHeight = NSScreen.screens[0].frame.maxY
    func global(_ point: NSPoint) -> CGPoint {
        let point = window.convertPoint(toScreen: point)
        return CGPoint(x: point.x, y: screenHeight - point.y)
    }
    let from = global(start), to = global(end), pointer = CGEvent(source: nil)?.location
    DispatchQueue.global(qos: .userInitiated).async {
        func post(_ type: CGEventType, _ point: CGPoint) {
            let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left)
            event?.setIntegerValueField(.mouseEventClickState, value: 1); event?.post(tap: .cghidEventTap)
        }
        post(.mouseMoved, from); Thread.sleep(forTimeInterval: 0.1)
        post(.leftMouseDown, from); Thread.sleep(forTimeInterval: 0.15)
        for step in 1...25 {
            let t = CGFloat(step) / 25
            post(.leftMouseDragged, CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t))
            Thread.sleep(forTimeInterval: 0.04)
        }
        Thread.sleep(forTimeInterval: 0.3); post(.leftMouseUp, to)
        if let pointer { Thread.sleep(forTimeInterval: 0.1); post(.mouseMoved, pointer) }
    }
    try await Task.sleep(nanoseconds: 2_000_000_000)
}
