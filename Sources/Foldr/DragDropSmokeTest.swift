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

    try await runExternalDragSmokeTest(source: source, root: root)
    if CommandLine.arguments.contains("--external-only") {
        try check(NSPasteboard.general.changeCount == clipboardRevision, "External dragging never changes the clipboard")
        return
    }

    if CommandLine.arguments.contains("--tabs-only") {
        try await runTabDragSmokeTest(source: source, root: root)
        try check(NSPasteboard.general.changeCount == clipboardRevision, "Cross-tab dragging never changes the clipboard")
        return
    }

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
    try await runFolderDropSmokeTest(source: source, otherPane: destination, root: root)
    try await runDragNavigationSmokeTest(source: source, otherPane: destination, root: root)
    try await runSpringFolderSmokeTest(source: source, otherPane: destination, root: root)
    try await runTabDragSmokeTest(source: source, root: root)
    try check(NSPasteboard.general.changeCount == clipboardRevision, "Dragging never changes the clipboard")
    print("DRAG DROP UI PASSED: List, Tiles, Photos, multi-selection, empty panes, cancellation, source identity, busy/same-directory rejection, refresh, and clipboard preservation")
}

@MainActor
private func runExternalDragSmokeTest(source: BrowserPaneController, root: URL) async throws {
    func check(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        if !condition() { throw SmokeFailure.failed(message) }
    }
    for mode in [FileViewMode.list, .tiles, .photos] {
        let directory = try FileSystem.createFolder(named: "Export-\(mode.rawValue)", in: root)
        let names = ["café #1 100%.jpg", "夏 photo.hif", "café #1 100%.raf"]
        for name in names { try Data(name.utf8).write(to: directory.appendingPathComponent(name)) }
        let folder = try FileSystem.createFolder(named: "Folder & files", in: directory)
        let expected = [directory.appendingPathComponent(names[0]), directory.appendingPathComponent(names[1]), folder]
        source.setViewMode(mode, persist: false); source.navigate(directory)
        let deadline = Date().addingTimeInterval(10)
        while source.isLoading || source.currentDirectory != directory {
            if Date() > deadline { throw SmokeFailure.failed("External drag fixtures did not load") }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        let rows = IndexSet(source.entries.indices.filter { expected.map(\.path).contains(source.entries[$0].url.path) })
        let board = NSPasteboard.withUniqueName()
        defer { source.endFileDrag(); board.releaseGlobally() }
        let writers = rows.compactMap { row in
            source.isGrid ? source.grid.collectionView(source.grid.collection, pasteboardWriterForItemAt: IndexPath(item: row, section: 0)) : source.tableView(source.table, pasteboardWriterForRow: row)
        }
        try check(writers.count == 3 && board.writeObjects(writers), "Files and folders publish one drag item each")
        func readURLs() -> [URL] {
            board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        }
        try check(readURLs().map(\.path).sorted() == expected.map(\.path).sorted(),
                  "Standard AppKit readers decode multiple file URLs with spaces, Unicode, #, %, and folders")
        let payload = source.resolveFileDrag(board)
        try check(payload?.entries.map(\.url.path).sorted() == expected.map(\.path).sorted(), "Standard file URLs coexist with internal move tokens")
        source.workspace?.dragNavigation.begin(payload!)
        source.table.deselectAll(nil)
        // Both native drag-ended callbacks use this cleanup, regardless of
        // whether the receiving app accepted the files or the drag was cancelled.
        source.endFileDrag()
        try check(source.resolveFileDrag(board) == nil && source.workspace?.dragNavigation.isActive == false, "External completion clears internal drag state")
        try check(readURLs().map(\.path).sorted() == expected.map(\.path).sorted(), "Standard URLs remain readable after drag cleanup")
        for name in names {
            let contents = try String(contentsOf: directory.appendingPathComponent(name), encoding: .utf8)
            try check(contents == name, "External copies preserve the original files and RAW companions")
        }
        try check(FileSystem.exists(folder), "External copies preserve source folders")
    }
    print("EXTERNAL DRAG UI PASSED: standard file URLs, multiple files/folders, special characters, Photos representatives, source preservation, and cleanup in List/Tiles/Photos")
}

@MainActor
private func runTabDragSmokeTest(source: BrowserPaneController, root: URL) async throws {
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
    let workspace = source.workspace!, window = source.window!, navigation = workspace.dragNavigation
    let app = NSApp as! NavigationApplication, sourceTab = workspace.activeTab!
    workspace.newTab()
    let targetTab = workspace.activeTab!, destination = workspace.activePane!
    let targetNumber = workspace.tabs.firstIndex(where: { $0 === targetTab })! + 1
    let sourceNumber = workspace.tabs.firstIndex(where: { $0 === sourceTab })! + 1
    defer { source.endFileDrag(); workspace.selectTab(sourceTab); workspace.closeTab(targetTab) }
    func key(_ text: String, modifiers: NSEvent.ModifierFlags = .command, repeatKey: Bool = false) throws {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 700,
                                    windowNumber: window.windowNumber, context: nil, characters: text,
                                    charactersIgnoringModifiers: text, isARepeat: repeatKey, keyCode: 0)!
        let movement = NSEvent.mouseEvent(with: .leftMouseDragged, location: .zero, modifierFlags: [], timestamp: 701,
                                         windowNumber: window.windowNumber, context: nil, eventNumber: 6143, clickCount: 1, pressure: 1)!
        app.postEvent(movement, atStart: true); app.postEvent(event, atStart: true)
        let next = app.nextEvent(matching: .leftMouseDragged, until: Date().addingTimeInterval(0.1), inMode: .eventTracking, dequeue: true)
        try check(next?.eventNumber == 6143, "Tab keys leave the drag movement event intact")
    }
    for mode in [FileViewMode.list, .tiles, .photos] {
        let from = try FileSystem.createFolder(named: "TabSource-\(mode.rawValue)", in: root)
        let to = try FileSystem.createFolder(named: "TabDestination-\(mode.rawValue)", in: root)
        let folder = try FileSystem.createFolder(named: "Hover", in: from)
        for name in ["a.jpg", "a.raf", "b.hif", "b.raf"] { try Data(name.utf8).write(to: from.appendingPathComponent(name)) }
        source.setViewMode(mode, persist: false); destination.setViewMode(mode, persist: false)
        source.navigate(from); destination.navigate(to)
        try await until("tab fixtures") { !source.isLoading && !destination.isLoading && source.currentDirectory == from && destination.currentDirectory == to }
        workspace.selectTab(sourceTab); workspace.activate(source); sourceTab.revealActivePane()
        let rows = IndexSet(source.entries.indices.filter { ["a.jpg", "b.hif"].contains(source.entries[$0].name) })
        source.table.selectRowIndexes(rows, byExtendingSelection: false)
        let drag = FixtureDrag(); drag.draggingSource = source.isGrid ? source.grid.collection : source.table
        drag.draggingDestinationWindow = window
        try check(drag.draggingPasteboard.writeObjects(rows.compactMap { source.fileDragWriter(for: $0) }), "Prepare a multi-file cross-tab drag")
        defer { source.endFileDrag(); drag.draggingPasteboard.releaseGlobally() }
        let payload = source.resolveFileDrag(drag.draggingPasteboard)!
        navigation.begin(payload)
        let folderRow = source.entries.firstIndex(where: { $0.url == folder })!
        window.contentView?.layoutSubtreeIfNeeded()
        if source.isGrid {
            let frame = source.grid.collection.collectionViewLayout!.layoutAttributesForItem(at: IndexPath(item: folderRow, section: 0))!.frame
            drag.draggingLocation = source.grid.collection.convert(NSPoint(x: frame.midX, y: frame.midY), to: nil)
        } else {
            drag.draggingLocation = source.table.convert(NSPoint(x: 70, y: source.table.rect(ofRow: folderRow).midY), to: nil)
        }
        try check(source.fileDropSurface.draggingEntered(drag) == .move && source.fileDropSurface.isFolderHoverPending, "Source folder hover is armed before switching tabs")
        try key("9")
        try check(workspace.activeTab === sourceTab && navigation.isActive, "Missing numbered tab leaves drag intact")
        try key(String(targetNumber))
        try check(workspace.activeTab === targetTab && navigation.pane === destination && navigation.isActive, "Command-number switches tabs inside drag tracking")
        try check(!source.fileDropSurface.isFolderHoverPending && !source.fileDropSurface.isDropHighlighted, "Tab switching cancels hidden folder hover and feedback")
        try check(!source.canReceiveFileDrag(payload, into: folder), "Hidden source cannot accept a stale drop")
        try check(source.resolveFileDrag(drag.draggingPasteboard)?.entries.map(\.url) == payload.entries.map(\.url), "Hidden tab retains every original drag token")
        try key("{", modifiers: [.command, .shift])
        try check(workspace.activeTab === sourceTab, "Shift-Command-[ cycles backward during a drag")
        try key("]", modifiers: [.command, .shift])
        try check(workspace.activeTab === targetTab, "Shift-Command-] cycles forward during a drag")
        try key("}", modifiers: [.command, .shift], repeatKey: true)
        try check(workspace.activeTab === targetTab, "Repeated tab key does not cycle through additional tabs")
        try key("[")
        try await until("destination Back") { !destination.isLoading && destination.currentDirectory.path == root.path }
        try check(source.currentDirectory == from, "Folder navigation after a tab switch targets the destination")
        try key("]")
        try await until("destination Forward") { !destination.isLoading && destination.currentDirectory == to }
        try check(FileSystem.exists(from.appendingPathComponent("a.jpg")) && destination.entries.isEmpty, "Switching tabs never moves files before a drop")

        let area = destination.fileDropSurface
        drag.draggingLocation = area.convert(NSPoint(x: 20, y: 40), to: nil)
        try check(area.draggingEntered(drag) == .move && area.isDropHighlighted, "Visible destination resolves a hidden-tab drag")
        navigation.end()
        try check(!area.isDropHighlighted && app.fileDragNavigation == nil && FileSystem.exists(from.appendingPathComponent("a.jpg")), "Cancel after switching clears feedback without moving files")
        workspace.selectTab(sourceTab); navigation.begin(payload)
        try key(String(targetNumber))
        if CommandLine.arguments.contains("--native-drag") {
            source.endFileDrag(); workspace.selectTab(sourceTab)
            source.table.selectRowIndexes(rows, byExtendingSelection: false)
            try await exerciseNativeFileDrag(source: source, destination: destination, firstRow: rows.first!, targetTabNumber: targetNumber)
        } else {
            try check(area.draggingEntered(drag) == .move && area.prepareForDragOperation(drag) && area.performDragOperation(drag), "Drop moves the held selection across tabs")
            source.endFileDrag()
        }
        try await until("cross-tab move and both refreshes") {
            !source.isLoading && !destination.isLoading && !source.isPerformingOperation && !destination.isPerformingOperation &&
            destination.entries.map(\.name).sorted() == ["a.jpg", "b.hif"] && !source.entries.contains { ["a.jpg", "b.hif"].contains($0.name) }
        }
        try check(destination.selectedEntries.map(\.name).sorted() == ["a.jpg", "b.hif"], "Cross-tab move selects moved files")
        try check(FileSystem.exists(from.appendingPathComponent("a.raf")) && FileSystem.exists(from.appendingPathComponent("b.raf")), "Cross-tab photo moves preserve RAW companions")
        let contents = try String(contentsOf: to.appendingPathComponent("a.jpg"), encoding: .utf8)
        try check(contents == "a.jpg", "Cross-tab move preserves contents")
        workspace.selectTab(number: sourceNumber)
    }
    print("TAB DRAG UI PASSED: tracking-loop numbered/cycling shortcuts, hidden source, hover cleanup, destination navigation, cancellation, multi-file moves, and both listings in List/Tiles/Photos")
}

@MainActor
private func runSpringFolderSmokeTest(source: BrowserPaneController, otherPane: BrowserPaneController, root: URL) async throws {
    func check(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        if !condition() { throw SmokeFailure.failed(message) }
    }
    func arrived(_ pane: BrowserPaneController, _ directory: URL) async throws {
        let deadline = Date().addingTimeInterval(10)
        while pane.isLoading || pane.isPerformingOperation || pane.currentDirectory != directory {
            if pane.currentDirectory.path == directory.standardizedFileURL.path && !pane.isLoading && !pane.isPerformingOperation { return }
            if Date() > deadline { throw SmokeFailure.failed("Spring loading didn't arrive at \(directory.path); current=\(pane.currentDirectory.path), loading=\(pane.isLoading)") }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }
    func dwell(_ seconds: TimeInterval? = nil) {
        let end = Date().addingTimeInterval(seconds ?? (PaneDropSurface.folderHoverDelay + 0.12))
        while Date() < end { _ = RunLoop.main.run(mode: .eventTracking, before: Date().addingTimeInterval(0.01)) }
    }
    func location(of folder: URL, in pane: BrowserPaneController) throws -> NSPoint {
        guard let row = pane.entries.firstIndex(where: { $0.url == folder }) else { throw SmokeFailure.failed("Spring folder missing") }
        pane.window?.contentView?.layoutSubtreeIfNeeded()
        if pane.isGrid {
            let path = IndexPath(item: row, section: 0)
            pane.grid.collection.scrollToItems(at: [path], scrollPosition: .top)
            guard let attributes = pane.grid.collection.collectionViewLayout?.layoutAttributesForItem(at: path) else { throw SmokeFailure.failed("Spring tile layout missing") }
            return pane.grid.collection.convert(NSPoint(x: attributes.frame.midX, y: attributes.frame.midY), to: nil)
        }
        pane.table.scrollRowToVisible(row)
        let frame = pane.table.rect(ofRow: row)
        return pane.table.convert(NSPoint(x: 70, y: frame.midY), to: nil)
    }
    let workspace = source.workspace!, navigation = source.workspace!.dragNavigation
    for mode in [FileViewMode.list, .tiles, .photos] {
        for samePane in [true, false] {
            let origin = try FileSystem.createFolder(named: "Spring-\(mode.rawValue)-\(samePane)", in: root)
            let destination = samePane ? origin : try FileSystem.createFolder(named: "SpringDestination-\(mode.rawValue)", in: root)
            let a = try FileSystem.createFolder(named: "Archive", in: destination)
            let b = try FileSystem.createFolder(named: "Collection", in: a)
            let c = try FileSystem.createFolder(named: "Keepers", in: b)
            let originals = ["one.jpg", "two.jpg"].map { origin.appendingPathComponent($0) }
            for file in originals { try Data(file.lastPathComponent.utf8).write(to: file) }
            let raw = origin.appendingPathComponent("one.raf"); try Data("raw".utf8).write(to: raw)
            source.setViewMode(mode, persist: false); otherPane.setViewMode(mode, persist: false)
            source.navigate(origin); otherPane.navigate(destination)
            try await arrived(source, origin); try await arrived(otherPane, destination)
            let pane = samePane ? source : otherPane, area = pane.fileDropSurface
            let rows = IndexSet(source.entries.indices.filter { originals.contains(source.entries[$0].url) })
            source.table.selectRowIndexes(rows, byExtendingSelection: false)
            let drag = FixtureDrag(); drag.draggingSource = source.isGrid ? source.grid.collection : source.table
            drag.draggingDestinationWindow = source.window
            drag.draggingPasteboard.writeObjects(rows.compactMap { source.fileDragWriter(for: $0) })
            let payload = source.resolveFileDrag(drag.draggingPasteboard)!
            defer { source.endFileDrag(); drag.draggingPasteboard.releaseGlobally() }
            navigation.begin(payload)

            if mode == .list && samePane {
                drag.draggingLocation = try location(of: a, in: pane)
                try check(area.draggingEntered(drag) == .move && area.isFolderHoverPending, "Folder dwell arms for a multi-file drag")
                area.draggingExited(drag); dwell()
                try check(!pane.isLoading && pane.currentDirectory == origin, "Leaving cancels pending folder opening")
                _ = area.draggingEntered(drag); navigation.end(); dwell()
                try check(!pane.isLoading && !area.isFolderHoverPending && originals.allSatisfy(FileSystem.exists), "Drag cancellation cancels timers and leaves every file untouched")
                navigation.begin(payload)
                _ = area.draggingEntered(drag)
                try check(area.prepareForDragOperation(drag) && !area.isFolderHoverPending, "Releasing early cancels hover and preserves direct folder drops")
                area.draggingExited(drag)
                // Back must cancel the folder timer instead of letting it open
                // behind the new parent listing. Returning to the source folder
                // is valid navigation even though dropping there is a no-op.
                _ = area.draggingEntered(drag); navigation.navigate(.back)
                try await arrived(pane, root); dwell()
                try check(pane.currentDirectory.path == root.path && !pane.isLoading, "Mouse navigation cancels spring loading")
                drag.draggingLocation = try location(of: origin, in: pane)
                _ = area.draggingEntered(drag)
                try check(area.isFolderHoverPending && !area.prepareForDragOperation(drag), "Can browse through the original source folder without accepting a same-folder move")
                area.draggingExited(drag); _ = area.draggingEntered(drag); dwell(); try await arrived(pane, origin)
            }

            for (level, folder) in [a, b, c].enumerated() {
                let point = try location(of: folder, in: pane)
                // Deliberate movement rearms hovering even when two nested
                // folders happen to occupy the same row/tile position.
                drag.draggingLocation = NSPoint(x: point.x + 14, y: point.y); _ = area.draggingUpdated(drag)
                drag.draggingLocation = point
                try check(area.draggingUpdated(drag) == .move && area.isFolderHoverPending, "Next folder arms after fresh pointer movement")
                if level == 0 && mode == .list && samePane {
                    dwell(0.4); drag.draggingLocation.x += 12; _ = area.draggingUpdated(drag); dwell(0.6)
                    try check(pane.currentDirectory == destination && !pane.isLoading, "Moving across the folder restarts the dwell")
                    dwell(0.35)
                } else { dwell() }
                try await arrived(pane, folder)
                try check(navigation.isActive && navigation.pane === pane, "Spring opening keeps the drag active in its pane")
                try check(source.resolveFileDrag(drag.draggingPasteboard)?.entries.map(\.url).sorted(by: { $0.path < $1.path }) == originals, "Original multi-selection survives every listing change")
                try check(originals.allSatisfy(FileSystem.exists), "Opening folders doesn't move files")
                if level == 0 {
                    _ = area.draggingUpdated(drag)
                    try check(!area.isFolderHoverPending, "A new folder under a stationary pointer does not auto-open")
                    dwell(); try check(!pane.isLoading && pane.currentDirectory == folder, "No unintended cascade through nested folders")
                }
            }
            drag.draggingLocation = area.convert(NSPoint(x: 12, y: area.bounds.height - 48), to: nil)
            try check(area.draggingUpdated(drag) == .move && area.prepareForDragOperation(drag) && area.performDragOperation(drag), "Multi-file drop at the final destination")
            try await arrived(pane, c)
            if !samePane { try await arrived(source, origin) }
            try check(!originals.contains(where: FileSystem.exists) && FileSystem.exists(raw), "Only dragged files move; RAW companion remains")
            for original in originals {
                let bytes = try String(contentsOf: c.appendingPathComponent(original.lastPathComponent), encoding: .utf8)
                try check(bytes == original.lastPathComponent, "Every dragged file arrives intact three levels deep")
            }
            source.endFileDrag()
            try check(workspace.allPanes.allSatisfy { !$0.fileDropSurface.isFolderHoverPending }, "All folder hover timers end with the drag")
        }
    }
    print("SPRING FOLDER UI PASSED: multi-file drags three levels deep in List/Tiles/Photos, same/cross-pane navigation, movement dwell, cancellation, Back, source-folder re-entry, direct drop, no cascade, content preservation, and cleanup")
}

@MainActor
private func runDragNavigationSmokeTest(source: BrowserPaneController, otherPane: BrowserPaneController, root: URL) async throws {
    func check(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        if !condition() { throw SmokeFailure.failed(message) }
    }
    func arrived(_ pane: BrowserPaneController, _ directory: URL) async throws {
        let deadline = Date().addingTimeInterval(10)
        while pane.isLoading || pane.isPerformingOperation || pane.currentDirectory != directory {
            if Date() > deadline { throw SmokeFailure.failed("Drag navigation didn't arrive at \(directory.path)") }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }
    // Exercise AppKit's tracking-mode timer without requiring physical mouse
    // automation or Accessibility access.
    func track(for seconds: TimeInterval) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { _ = RunLoop.main.run(mode: .eventTracking, before: Date().addingTimeInterval(0.01)) }
    }
    guard let workspace = source.workspace, let window = source.window as? NavigationWindow,
          let app = NSApp as? NavigationApplication,
          let back = workspace.buttons["back"] as? NavigationDropButton,
          let forward = workspace.buttons["forward"] as? NavigationDropButton else { throw SmokeFailure.failed("Drag-aware application/navigation buttons missing") }
    func queuedNavigation(_ event: NSEvent) throws {
        let marker = NSEvent.mouseEvent(with: .leftMouseDragged, location: .zero, modifierFlags: [], timestamp: 123, windowNumber: window.windowNumber, context: nil, eventNumber: 6142, clickCount: 1, pressure: 1)!
        app.postEvent(marker, atStart: true); app.postEvent(event, atStart: true)
        let next = app.nextEvent(matching: .leftMouseDragged, until: Date().addingTimeInterval(0.1), inMode: .eventTracking, dequeue: true)
        try check(next?.eventNumber == 6142, "Navigation is consumed inside the native tracking loop without consuming drag movement")
    }
    func mouse(_ button: UInt32, down: Bool = false) throws {
        let raw = CGEvent(mouseEventSource: nil, mouseType: down ? .otherMouseDown : .otherMouseUp, mouseCursorPosition: .zero, mouseButton: CGMouseButton(rawValue: button)!)!
        try queuedNavigation(NSEvent(cgEvent: raw)!)
    }
    var swipeTime: TimeInterval = 200
    for mode in [FileViewMode.list, .tiles, .photos] {
        let parent = try FileSystem.createFolder(named: "DragNavigation-\(mode.rawValue)", in: root)
        let child = try FileSystem.createFolder(named: "Child", in: parent)
        let otherChild = try FileSystem.createFolder(named: "Other", in: parent)
        let photo = child.appendingPathComponent("photo.jpg"), raw = child.appendingPathComponent("photo.raf")
        try Data("rendered".utf8).write(to: photo); try Data("raw".utf8).write(to: raw)
        source.setViewMode(mode, persist: false); source.navigate(child); otherPane.navigate(otherChild)
        try await arrived(source, child); try await arrived(otherPane, otherChild)
        let row = source.entries.firstIndex(where: { $0.url == photo })!
        source.table.selectRowIndexes([row], byExtendingSelection: false)
        let drag = FixtureDrag(); drag.draggingSource = source.isGrid ? source.grid.collection : source.table
        drag.draggingDestinationWindow = window; drag.draggingPasteboard.writeObjects([source.fileDragWriter(for: row)!])
        defer { drag.draggingPasteboard.releaseGlobally(); source.endFileDrag() }
        workspace.dragNavigation.begin(source.resolveFileDrag(drag.draggingPasteboard)!)
        try check(app.fileDragNavigation === workspace.dragNavigation, "Native tracking routing starts with a file drag")
        try mouse(3, down: true); try check(!source.isLoading, "Side-button press doesn't double-navigate")
        try mouse(3); try await arrived(source, parent)
        try check(source.resolveFileDrag(drag.draggingPasteboard)?.entries.map(\.url) == [photo], "Drag keeps original image after listing and selection change")
        try mouse(4); try await arrived(source, child)
        let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 130, windowNumber: window.windowNumber, context: nil, characters: "[", charactersIgnoringModifiers: "[", isARepeat: false, keyCode: 33)!
        try queuedNavigation(key); try await arrived(source, parent)
        swipeTime += 10
        window.handleNavigationSwipe(deltaX: -1, deltaY: 0, phase: .began, timestamp: swipeTime)
        window.handleNavigationSwipe(deltaX: 0, deltaY: 0, phase: .ended, timestamp: swipeTime + 0.01)
        try await arrived(source, child)
        try check(back.draggingEntered(drag) == .move && back.isHoverPending, "Back hover arms")
        back.draggingExited(drag); track(for: 0.75)
        try check(!source.isLoading && source.currentDirectory == child, "Leaving before dwell cancels navigation")
        try check(back.draggingEntered(drag) == .move, "Back hover rearms")
        track(for: 0.75); try await arrived(source, parent)
        _ = back.draggingUpdated(drag); track(for: 0.75)
        try check(!source.isLoading && source.currentDirectory == parent && !back.isHoverPending, "Stationary hover advances once")
        back.draggingExited(drag)
        try check(forward.draggingEntered(drag) == .move, "Forward supports dragging hover too")
        track(for: 0.75); try await arrived(source, child); forward.draggingExited(drag)
        _ = back.draggingEntered(drag); try mouse(3); try await arrived(source, parent)
        track(for: 0.75)
        try check(source.currentDirectory == parent && !source.isLoading, "Mouse navigation cancels pending hover to prevent a double hop")
        back.draggingExited(drag)

        // Navigation follows the hovered pane, while the payload keeps its source.
        _ = otherPane.fileDropSurface.draggingEntered(drag)
        try mouse(3); try await arrived(otherPane, parent)
        try check(source.currentDirectory == parent && workspace.dragNavigation.pane === otherPane, "Mouse Back follows the hovered pane")
        otherPane.fileDropSurface.draggingExited(drag)
        try check(!back.prepareForDragOperation(drag) && FileSystem.exists(photo), "Releasing over navigation never moves files")
        let area = source.fileDropSurface
        drag.draggingLocation = area.convert(NSPoint(x: 12, y: area.bounds.height - 48), to: nil)
        try check(area.draggingEntered(drag) == .move && area.performDragOperation(drag), "Drop into parent after navigation")
        try await arrived(source, parent)
        let moved = parent.appendingPathComponent("photo.jpg")
        try check(FileSystem.exists(moved) && !FileSystem.exists(photo) && FileSystem.exists(raw), "Only dragged image moves from original child into parent")
        try check(source.selectedEntries.map(\.url) == [moved], "Moved image selected in parent")
        let unrelatedKey = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 456, windowNumber: window.windowNumber, context: nil, characters: "x", charactersIgnoringModifiers: "x", isARepeat: false, keyCode: 7)!
        try queuedNavigation(unrelatedKey)
        source.endFileDrag()
        try check(!workspace.dragNavigation.isActive && app.fileDragNavigation == nil && !back.isHoverPending && !forward.isHoverPending, "Drag end removes routing and hover timers")
        let restored = app.nextEvent(matching: .keyDown, until: Date().addingTimeInterval(0.1), inMode: .default, dequeue: true)
        try check(restored?.timestamp == 456 && restored?.characters == "x", "Unrelated input is preserved until tracking ends")
    }
    print("DRAG NAVIGATION UI PASSED: native tracking-loop side buttons/shortcuts, Options+ gesture routing, hover Back/Forward, dwell cancellation, one-step hover, pane targeting, frozen payload, parent drop, and cleanup")
}

@MainActor
private func runFolderDropSmokeTest(source: BrowserPaneController, otherPane: BrowserPaneController, root: URL) async throws {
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
    func location(of name: String, in pane: BrowserPaneController) throws -> NSPoint {
        guard let row = pane.entries.firstIndex(where: { $0.name == name }) else { throw SmokeFailure.failed("Missing drop target: \(name)") }
        pane.window?.contentView?.layoutSubtreeIfNeeded()
        if pane.isGrid {
            let path = IndexPath(item: row, section: 0)
            pane.grid.collection.scrollToItems(at: [path], scrollPosition: .top)
            guard let layout = pane.grid.collection.collectionViewLayout?.layoutAttributesForItem(at: path) else { throw SmokeFailure.failed("Missing tile layout") }
            return pane.grid.collection.convert(NSPoint(x: layout.frame.midX, y: layout.frame.midY), to: nil)
        }
        pane.table.scrollRowToVisible(row)
        let rect = pane.table.rect(ofRow: row)
        return pane.table.convert(NSPoint(x: 70, y: rect.midY), to: nil)
    }
    for mode in [FileViewMode.list, .tiles, .photos] {
        for samePane in [true, false] {
            let from = try FileSystem.createFolder(named: "FolderDrop-\(mode.rawValue)-\(samePane)", in: root)
            let parent = samePane ? from : try FileSystem.createFolder(named: "Target-\(mode.rawValue)", in: root)
            let firstTarget = try FileSystem.createFolder(named: "Target A", in: parent)
            let finalTarget = try FileSystem.createFolder(named: "Target B", in: parent)
            let movingFolder = try FileSystem.createFolder(named: "Move folder", in: from)
            try Data("inside".utf8).write(to: movingFolder.appendingPathComponent("inside.txt"))
            for name in ["one.jpg", "two.hif", "two.raf"] { try Data("fixture".utf8).write(to: from.appendingPathComponent(name)) }
            try Data("keep".utf8).write(to: firstTarget.appendingPathComponent("one.jpg"))
            source.setViewMode(mode, persist: false); otherPane.setViewMode(mode, persist: false)
            source.navigate(from); otherPane.navigate(parent)
            try await until("folder drop fixtures") { !source.isLoading && !otherPane.isLoading && source.currentDirectory == from && otherPane.currentDirectory == parent }
            let targetPane = samePane ? source : otherPane, area = targetPane.fileDropSurface
            let rows = IndexSet(source.entries.indices.filter { ["one.jpg", "two.hif", "Move folder"].contains(source.entries[$0].name) })
            source.table.selectRowIndexes(rows, byExtendingSelection: false)
            let drag = FixtureDrag(); drag.draggingSource = source.isGrid ? source.grid.collection : source.table
            drag.draggingDestinationWindow = source.window
            let writers = rows.compactMap { source.fileDragWriter(for: $0) }
            try check(writers.count == 3 && drag.draggingPasteboard.writeObjects(writers), "Drag contains selected files and a folder")
            defer { drag.draggingPasteboard.releaseGlobally() }

            drag.draggingLocation = try location(of: "Move folder", in: source)
            try check(source.fileDropSurface.draggingEntered(drag).isEmpty, "Cannot drop a selection into a folder included in that selection")
            source.fileDropSurface.draggingExited(drag)
            drag.draggingLocation = try location(of: "Target A", in: targetPane)
            let target = targetPane.fileDropTarget(at: drag.draggingLocation)
            try check(target.directory == firstTarget && target.outline?.isEmpty == false, "Folder under pointer is the destination in every view")
            try check(area.draggingEntered(drag) == .move && area.highlightedFolderRect == target.outline, "Folder row/tile receives its own highlight")

            // A collision in the nested target must not move anything or leave
            // a same-pane operation permanently busy.
            try check(area.performDragOperation(drag), "Folder collision is checked off the main thread")
            try await until("collision recovery") { !source.isPerformingOperation && !targetPane.isPerformingOperation && !source.isLoading && !targetPane.isLoading }
            try check(FileSystem.exists(from.appendingPathComponent("one.jpg")) && FileSystem.exists(movingFolder), "Collision leaves the whole selection in place")
            let preserved = try String(contentsOf: firstTarget.appendingPathComponent("one.jpg"), encoding: .utf8)
            try check(preserved == "keep", "Existing nested file stays intact")

            drag.draggingLocation = try location(of: "Target A", in: targetPane)
            try check(area.draggingEntered(drag) == .move, "Drag can start again after failure")
            drag.draggingLocation = try location(of: "Target B", in: targetPane)
            try check(area.draggingUpdated(drag) == .move && area.highlightedFolderRect == targetPane.fileDropTarget(at: drag.draggingLocation).outline, "Highlight follows the folder under the pointer")
            try check(area.prepareForDragOperation(drag) && area.performDragOperation(drag), "Folder drop starts move")
            try await until("move into folder and refresh") {
                !source.isPerformingOperation && !targetPane.isPerformingOperation && !source.isLoading && !targetPane.isLoading &&
                !source.entries.contains(where: { ["one.jpg", "two.hif", "Move folder"].contains($0.name) })
            }
            try check(targetPane.currentDirectory == parent, "Dropping into a folder keeps the parent view open")
            try check(targetPane.selectedEntries.map(\.url) == [finalTarget], "Destination folder is selected after the move")
            try check(FileSystem.exists(finalTarget.appendingPathComponent("one.jpg")) && FileSystem.exists(finalTarget.appendingPathComponent("two.hif")) && FileSystem.exists(finalTarget.appendingPathComponent("Move folder/inside.txt")), "Files and folder moved into the hovered folder")
            try check(FileSystem.exists(from.appendingPathComponent("two.raf")), "Unselected RAW companion stays behind")
            try check(!area.isDropHighlighted, "Folder highlight clears after drop")
        }
    }
    print("FOLDER DROP UI PASSED: same-pane and cross-pane moves in List/Tiles/Photos, folder hit testing and highlighting, retargeting, selected-folder rejection, collision recovery, content preservation, and refresh")
}

/// Opt-in WindowServer drag verification. Uses only disposable fixtures and
/// restores the pointer; ordinary smoke checks don't inject global mouse events.
@MainActor
private func exerciseNativeFileDrag(source: BrowserPaneController, destination: BrowserPaneController, firstRow: Int, targetTabNumber: Int? = nil) async throws {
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
        if let targetTabNumber {
            post(.leftMouseDragged, CGPoint(x: from.x + 12, y: from.y + 12)); Thread.sleep(forTimeInterval: 0.2)
            let codes: [CGKeyCode] = [18, 19, 20, 21, 23, 22, 26, 28, 25]
            for down in [true, false] {
                let event = CGEvent(keyboardEventSource: nil, virtualKey: codes[targetTabNumber - 1], keyDown: down)
                event?.flags = .maskCommand; event?.post(tap: .cghidEventTap)
            }
            Thread.sleep(forTimeInterval: 0.3)
        }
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
