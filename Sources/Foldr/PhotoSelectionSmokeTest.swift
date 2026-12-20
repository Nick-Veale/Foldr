import AppKit
import FoldrCore

@MainActor
func runPhotoSelectionSmokeTest(_ browser: BrowserPaneController) async throws {
    func check(_ value: @autoclosure () -> Bool, _ message: String) throws {
        if !value() { throw SmokeFailure.failed(message) }
    }
    func until(_ message: String, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(10)
        while !condition() {
            if Date() > deadline { throw SmokeFailure.failed("Timed out: \(message)") }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }
    guard let window = browser.window else { throw SmokeFailure.failed("Selection test needs a window") }
    let previousFrame = window.frame
    defer { window.setFrame(previousFrame, display: true) }
    let fm = FileManager.default, previous = browser.currentDirectory, previousMode = browser.viewMode
    let root = fm.temporaryDirectory.appendingPathComponent("FoldrPhotoSelection-\(UUID().uuidString)")
    try fm.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: root) }
    let child = try FileSystem.createFolder(named: "Album", in: root)
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 8,
                                  bitsPerSample: 8, samplesPerPixel: 3, hasAlpha: false,
                                  isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let jpeg = bitmap.representation(using: .jpeg, properties: [:])!
    for index in 0..<240 {
        let name = String(format: "Photo%04d", index)
        try jpeg.write(to: root.appendingPathComponent(name + ".jpg"))
        try Data("RAW fixture".utf8).write(to: root.appendingPathComponent(name + ".raf"))
        if index < 8 { try jpeg.write(to: child.appendingPathComponent(name + ".jpg")) }
    }
    let collection = browser.grid.collection
    window.setContentSize(NSSize(width: 1100, height: 760))
    window.makeKeyAndOrderFront(nil); browser.focusFiles()
    try await until("key window") { window.isKeyWindow }

    func click(_ row: Int, modifiers: NSEvent.ModifierFlags = []) async throws {
        let path = IndexPath(item: row, section: 0)
        window.contentView?.layoutSubtreeIfNeeded()
        guard let frame = collection.layoutAttributesForItem(at: path)?.frame else {
            throw SmokeFailure.failed("Missing layout for tile \(row)")
        }
        let clip = browser.grid.contentView
        clip.scroll(to: NSPoint(x: 0, y: max(0, frame.midY - clip.bounds.height / 2)))
        browser.grid.reflectScrolledClipView(clip)
        window.contentView?.layoutSubtreeIfNeeded()
        try await until("visible tile \(row)") {
            collection.visibleRect.contains(NSPoint(x: frame.midX, y: frame.midY)) && collection.item(at: path) != nil
        }
        let point = collection.convert(NSPoint(x: frame.midX, y: frame.midY), to: nil)
        let timestamp = ProcessInfo.processInfo.systemUptime
        func event(_ type: NSEvent.EventType) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: point, modifierFlags: modifiers, timestamp: timestamp,
                              windowNumber: window.windowNumber, context: nil, eventNumber: 6150,
                              clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0)!
        }
        var dispatched = false
        let monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
            if event.windowNumber == window.windowNumber && event.eventNumber == 6150 { dispatched = true }
            return event
        }
        defer { if let monitor { NSEvent.removeMonitor(monitor) } }
        // Dispatch both events through NSApplication so native selection sees
        // the correct currentEvent and modifier state, just as a physical click.
        NSApp.postEvent(event(.leftMouseUp), atStart: true)
        NSApp.postEvent(event(.leftMouseDown), atStart: true)
        try await until("dispatched click \(row)") { dispatched }
        try await Task.sleep(nanoseconds: 40_000_000)
    }
    func selected(_ expected: IndexSet, _ message: String) throws {
        try check(collection.selectionIndexes == expected,
                  "\(message): grid expected \(expected), got \(collection.selectionIndexes)")
        try check(browser.table.selectedRowIndexes == expected, "\(message): selection reaches file actions")
        try check(browser.selectedEntries.map(\.url) == expected.map { browser.entries[$0].url }, "\(message): exact files selected")
    }

    for mode in [FileViewMode.photos, .tiles] {
        browser.setViewMode(mode, persist: false); browser.navigate(root)
        try await until("selection fixtures in \(mode)") {
            !browser.isLoading && browser.currentDirectory.path == root.path && browser.entries.count == (mode == .photos ? 241 : 481)
        }
        window.contentView?.layoutSubtreeIfNeeded(); browser.focusFiles()
        try await click(3); try selected([3], "Initial click")
        try await click(175, modifiers: .shift)
        try selected(IndexSet(integersIn: 3...175), "Range across many rows")
        try check(!collection.visibleRect.intersects(collection.layoutAttributesForItem(at: IndexPath(item: 3, section: 0))!.frame), "Anchor has scrolled offscreen")
        try check(collection.visibleItems().count < browser.entries.count / 2, "Range selection keeps tiles virtualized")
        if mode == .photos {
            try check(browser.selectedEntries.allSatisfy { $0.url.pathExtension == "jpg" }, "Ranges exclude hidden RAW companions")
        }
        try await click(90, modifiers: .shift)
        try selected(IndexSet(integersIn: 3...90), "Repeated Shift-click shrinks from original anchor")
        try await click(175); try selected([175], "New reverse anchor"); try await click(3, modifiers: .shift)
        try selected(IndexSet(integersIn: 3...175), "Reverse range across scrolling")
        try await click(90); try await click(175, modifiers: .shift); try await click(3, modifiers: .shift)
        try selected(IndexSet(integersIn: 3...90), "Range crosses the original anchor")
        browser.table.deselectAll(nil)
        try await click(3); try await click(200, modifiers: .command)
        try selected([3, 200], "Command-click keeps disjoint selection")
        try await click(205, modifiers: [.command, .shift])
        try selected(IndexSet(integersIn: 200...205).union([3]), "Command-Shift adds a range")
        try await click(204, modifiers: .shift)
        try selected(IndexSet(integersIn: 200...204), "Shift replaces unrelated selection")
        try await click(12); try await click(16, modifiers: .shift)
        try selected(IndexSet(integersIn: 12...16), "Normal click starts a new anchor")
        try await click(150)
        let right = String(UnicodeScalar(NSRightArrowFunctionKey)!)
        collection.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                                timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                                characters: right, charactersIgnoringModifiers: right, isARepeat: false, keyCode: 124)!)
        try selected([151], "Arrow navigation still works")
        try await click(160, modifiers: .shift)
        try selected(IndexSet(integersIn: 151...160), "Shift uses keyboard selection as anchor")
        browser.table.deselectAll(nil)
        try await click(140, modifiers: .shift); try selected([140], "Shift with no selection selects clicked tile")
        browser.navigate(child)
        try await until("new folder") { !browser.isLoading && browser.currentDirectory.path == child.path && browser.entries.count == 8 }
        try await click(4, modifiers: .shift); try selected([4], "Navigation clears stale anchor")
    }
    browser.setViewMode(previousMode, persist: false); browser.navigate(previous)
    try await until("restore folder") { !browser.isLoading && browser.currentDirectory.path == previous.path }
    print("PHOTO SELECTION CHECK PASSED: native clicks, offscreen ranges in Photos/Tiles, reverse/shrinking ranges, Command-click, keyboard anchors, navigation reset, virtualized tiles, and rendered-only photo actions.")
}
