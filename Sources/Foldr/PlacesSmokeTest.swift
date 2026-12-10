import AppKit
import FoldrCore

@MainActor
func runPlacesSmokeTest(_ workspace: BrowserWindowController) async throws {
    func check(_ value: @autoclosure () -> Bool, _ message: String) throws {
        if !value() { throw SmokeFailure.failed(message) }
    }
    func until(_ message: String, _ condition: () -> Bool) async throws {
        let end = Date().addingTimeInterval(8)
        while !condition() {
            if Date() > end { throw SmokeFailure.failed("Timed out: \(message)") }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }
    let fm = FileManager.default, sidebar = workspace.sidebar, browser = workspace.activePane!
    let originalPlaces = sidebar.places, originalFrame = workspace.window!.frame
    let root = fm.temporaryDirectory.appendingPathComponent("FoldrPlacesUI-\(UUID().uuidString)", isDirectory: true)
    try fm.createDirectory(at: root, withIntermediateDirectories: false)
    defer {
        for url in sidebar.places { sidebar.removePlace(url) }; sidebar.addPlaces(originalPlaces)
        workspace.window?.setFrame(originalFrame, display: true)
        try? fm.removeItem(at: root)
    }
    let first = try FileSystem.createFolder(named: "First", in: root)
    let second = try FileSystem.createFolder(named: "Second", in: root)
    try Data("keep me".utf8).write(to: root.appendingPathComponent("keep.txt"))
    browser.navigate(root); browser.setViewMode(.list, persist: false)
    try await until("Places fixture") { !browser.isLoading && browser.entries.count == 3 }
    let currentItem = NSApp.mainMenu?.items.flatMap { $0.submenu?.items ?? [] }.first { $0.title == "Add Current Folder to Places" }
    try check(currentItem?.target === browser && browser.validateMenuItem(currentItem!), "Go menu adds the active folder")
    NSApp.sendAction(currentItem!.action!, to: currentItem!.target, from: currentItem)
    try check(sidebar.containsPlace(root) && !browser.validateMenuItem(currentItem!), "Current folder is added once")
    let addItem = browser.table.menu!.items.first { $0.title == "Add to Places" }!
    browser.table.selectRowIndexes(IndexSet([0, 1]), byExtendingSelection: false)
    try check(browser.validateMenuItem(addItem), "Multiple folders can be added from the context menu")
    NSApp.sendAction(addItem.action!, to: addItem.target, from: addItem)
    try check(sidebar.containsPlace(first) && sidebar.containsPlace(second) && !browser.validateMenuItem(addItem), "Selected folders added without duplicates")
    browser.table.selectRowIndexes(IndexSet(integer: 2), byExtendingSelection: false)
    try check(!browser.validateMenuItem(addItem), "Files cannot be added as Places")
    sidebar.removePlace(second)
    for mode: FileViewMode in [.tiles, .photos] {
        browser.setViewMode(mode, persist: false)
        try await until("Places view mode") { !browser.isLoading && browser.entries.count == (mode == .photos ? 2 : 3) }
        let index = browser.entries.firstIndex { $0.url.path == second.path }!
        browser.grid.collection.selectionIndexes = IndexSet(integer: index); browser.grid.selectionChanged()
        let gridItem = browser.grid.collection.menu!.items.first { $0.title == "Add to Places" }!
        try check(browser.validateMenuItem(gridItem), "Folder action works in Tiles and Photos")
        NSApp.sendAction(gridItem.action!, to: gridItem.target, from: gridItem)
        try check(sidebar.containsPlace(second), "Grid context menu pins the selected folder")
        sidebar.removePlace(second)
    }
    func button(for url: URL) -> NSButton? {
        sidebar.placesScroll.documentView?.subviews.compactMap { $0 as? NSButton }.first {
            ($0.menu?.items.first?.representedObject as? URL)?.path == url.path
        }
    }
    let pinned = button(for: first)!
    pinned.performClick(nil)
    try await until("Place navigation") { !browser.isLoading && browser.currentDirectory.path == first.path }
    func choices(_ button: NSButton) -> [NSMenuItem] {
        button.menu!.items.first { $0.title == "Change Icon" }!.submenu!.items.filter { !$0.isSeparatorItem }
    }
    func choose(_ title: String, for button: NSButton) {
        let item = choices(button).first { $0.title == title }!
        NSApp.sendAction(item.action!, to: item.target, from: item)
    }
    try check(choices(pinned).count == PlaceIcon.allCases.count + 1 && choices(pinned).allSatisfy { $0.image != nil }, "All icon choices have previews, including Default")
    let previousScroll = sidebar.placesScroll.contentView.bounds.origin
    let previousEntries = browser.entries
    choose("Camera", for: pinned)
    try check(pinned.image === Retro.icon(.photos, size: 23) && button(for: first) === pinned, "Icon selection updates the existing shortcut")
    try check(choices(pinned).filter { $0.state == .on }.map(\.title) == ["Camera"], "The icon menu checks the current choice")
    try check(browser.currentDirectory.path == first.path && browser.entries == previousEntries && !browser.isLoading && sidebar.placesScroll.contentView.bounds.origin == previousScroll, "Changing an icon preserves navigation and scrolling")
    sidebar.addPlaces([second])
    let rebuilt = button(for: first)!
    try check(rebuilt.image === Retro.icon(.photos, size: 23), "Adding another Place preserves chosen icons")
    let savedTheme = AppearanceSettings.shared.theme
    for theme: AppTheme in [.cream, .ayuMirage, .windowsXP] {
        AppearanceSettings.shared.setTheme(theme, persist: false)
        try check(rebuilt.image === Retro.icon(.photos, size: 23) && choices(rebuilt).first { $0.title == "Camera" }!.image === Retro.icon(.photos, size: 18), "Sidebar and menu icons follow the theme")
    }
    AppearanceSettings.shared.setTheme(savedTheme, persist: false)
    choose("Default", for: rebuilt)
    try check(rebuilt.image === Retro.icon(.folder, size: 23) && choices(rebuilt).first?.state == .on, "Default restores a custom folder's original icon")
    let home = button(for: originalPlaces[0])!
    choose("Music", for: home); choose("Default", for: home)
    try check(home.image === Retro.icon(.home, size: 23), "Default restores the special icon on built-in Places")
    if let index = CommandLine.arguments.firstIndex(of: "--places-icons-preview"), CommandLine.arguments.indices.contains(index + 1) {
        // A contact sheet of the actual menu images, containing no user content.
        let preview = NSImage(size: NSSize(width: 480, height: 640))
        preview.lockFocusFlipped(true)
        for (column, theme) in [AppTheme.cream, .ayuMirage].enumerated() {
            AppearanceSettings.shared.setTheme(theme, persist: false)
            let x = CGFloat(column) * 240
            Retro.panel.setFill(); NSRect(x: x, y: 0, width: 240, height: 640).fill()
            let attributes: [NSAttributedString.Key: Any] = [.font: Retro.font(12), .foregroundColor: Retro.ink]
            (theme.title as NSString).draw(at: NSPoint(x: x + 18, y: 16), withAttributes: attributes)
            for (row, item) in choices(rebuilt).enumerated() {
                let y = 48 + CGFloat(row) * 34
                item.image!.draw(in: NSRect(x: x + 18, y: y, width: 24, height: 24), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                (item.title as NSString).draw(at: NSPoint(x: x + 54, y: y + 5), withAttributes: attributes)
            }
        }
        preview.unlockFocus()
        AppearanceSettings.shared.setTheme(savedTheme, persist: false)
        guard let data = preview.tiffRepresentation.flatMap({ NSBitmapImageRep(data: $0)?.representation(using: .png, properties: [:]) }) else { throw SmokeFailure.failed("Could not render Places icons") }
        try data.write(to: URL(fileURLWithPath: CommandLine.arguments[index + 1]))
    }
    let treeRows = sidebar.outline.numberOfRows
    let removeItem = rebuilt.menu!.items.first { $0.title == "Remove from Places" }!
    NSApp.sendAction(removeItem.action!, to: removeItem.target, from: removeItem)
    try check(!sidebar.containsPlace(first) && !browser.isLoading && browser.currentDirectory.path == first.path, "Removing a Place keeps the current folder open")
    try check(sidebar.outline.numberOfRows == treeRows && fm.fileExists(atPath: first.path), "Removing a shortcut preserves the folder and tree")

    for url in sidebar.places { sidebar.removePlace(url) }
    try check(sidebar.places.isEmpty && sidebar.placesScroll.documentView?.subviews.compactMap { $0 as? NSButton }.isEmpty == true, "All default Places can be removed")
    let offline = (1...30).map { URL(fileURLWithPath: "/Volumes/Disconnected/Archive \($0)", isDirectory: true) }
    sidebar.addPlaces(offline)
    try check(button(for: offline.last!)!.visibleRect.height > 0, "Newly added Place scrolls into view")
    workspace.window?.setContentSize(NSSize(width: 1060, height: 640))
    try await Task.sleep(nanoseconds: 150_000_000)
    workspace.window?.contentView?.layoutSubtreeIfNeeded()
    try check(sidebar.placesScroll.documentView!.frame.height > sidebar.placesScroll.contentSize.height, "Long Places lists scroll")
    try check(sidebar.outline.enclosingScrollView!.frame.height >= 99, "Places preserve room for the folder tree at minimum window size")
    let originalTheme = AppearanceSettings.shared.theme
    AppearanceSettings.shared.setTheme(.cream, persist: false)
    AppearanceSettings.shared.setTheme(.ayuMirage, persist: false)
    AppearanceSettings.shared.setTheme(originalTheme, persist: false)
    try check(sidebar.places == offline, "Theme changes preserve Places")
    let docsSidebar = Sidebar(documentationRoot: root, placesStore: PlacesStore(preferences: nil))
    try check(docsSidebar.places.allSatisfy { $0.path == "/" || $0.path == root.path || $0.path.hasPrefix(root.path + "/") }, "Documentation never shows personal Places")
    // A desktop tiling manager can override the window size above. Also check
    // a fixed-size sidebar independently of WindowServer and saved window state.
    docsSidebar.frame = NSRect(x: 0, y: 0, width: 210, height: 509)
    docsSidebar.addPlaces(offline); docsSidebar.layoutSubtreeIfNeeded()
    try check(docsSidebar.outline.enclosingScrollView!.frame.height >= 99 && docsSidebar.placesScroll.frame.maxY <= 509, "Places fit a minimum-size sidebar without crowding out the tree")
    browser.setViewMode(.list, persist: false)
    print("PLACES SMOKE PASSED: add current/selected folders, List/Tiles/Photos menus, icon choices/previews/checkmarks/reset, themed icons without navigation or scroll changes, shortcut navigation/removal, removable defaults, scrolling, and screenshot privacy.")
}
