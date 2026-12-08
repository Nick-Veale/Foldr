import AppKit
import FoldrCore

@MainActor
func runFolderNavigationSmokeTest(_ browser: BrowserWindowController) async throws {
    let fm = FileManager.default, previous = browser.currentDirectory
    let root = fm.temporaryDirectory.appendingPathComponent("FoldrNavigation-\(UUID().uuidString)")
    try fm.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: root) }
    let pictures = try FileSystem.createFolder(named: "Pictures", in: root)
    let images = try FileSystem.createFolder(named: "Test Images", in: pictures)
    let other = try FileSystem.createFolder(named: "Other Photos", in: pictures)
    let back = NSMenuItem(title: "Back", action: #selector(browser.goBack), keyEquivalent: "")
    let forward = NSMenuItem(title: "Forward", action: #selector(browser.goForward), keyEquivalent: "")
    func check(_ value: @autoclosure () -> Bool, _ message: String) throws {
        if !value() { throw SmokeFailure.failed(message) }
    }
    func arrived(_ url: URL) async throws {
        let deadline = Date().addingTimeInterval(8)
        while browser.isLoading || browser.currentDirectory.path != url.standardizedFileURL.path {
            if Date() > deadline { throw SmokeFailure.failed("Navigation didn't arrive at \(url.path)") }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }
    func swipe(_ x: CGFloat, at time: Double) {
        let window = browser.window as! NavigationWindow
        window.handleNavigationSwipe(deltaX: x, deltaY: 0, phase: .began, timestamp: time)
        window.handleNavigationSwipe(deltaX: 0, deltaY: 0, phase: .ended, timestamp: time + 0.01)
    }
    browser.navigate(images); try await arrived(images)
    try check(browser.validateMenuItem(back) && !browser.validateMenuItem(forward), "Direct folder jump starts with only Back available")
    swipe(1, at: 10); try await arrived(pictures)
    try check(browser.validateMenuItem(forward), "Logitech Back enables Forward to the child")
    try check(browser.selectedEntries.map(\.url.path) == [images.path], "The folder just left is selected in its parent")
    browser.refresh(); try await arrived(pictures)
    try check(browser.validateMenuItem(forward), "Refresh preserves the return path")
    swipe(-1, at: 11); try await arrived(images)
    try check(!browser.validateMenuItem(forward), "Forward is disabled after returning to the deepest folder")
    // Two events before either asynchronous listing returns must climb two levels.
    swipe(1, at: 12); swipe(1, at: 13); try await arrived(root)
    swipe(-1, at: 14); swipe(-1, at: 15); try await arrived(images)
    swipe(1, at: 16); try await arrived(pictures)
    browser.navigate(other); try await arrived(other)
    try check(!browser.validateMenuItem(forward), "Entering a different folder clears the old forward path")
    browser.goUp(); try await arrived(pictures)
    browser.goForward(); try await arrived(other)
    // A failed read must not consume the return destination or change the current folder.
    browser.goBack(); try await arrived(pictures)
    try fm.removeItem(at: other)
    browser.goForward(); try await arrived(pictures)
    try check(browser.validateMenuItem(forward), "Failed Forward preserves its destination for retry")
    try fm.createDirectory(at: other, withIntermediateDirectories: false)
    browser.goForward(); try await arrived(other)
    browser.navigate(previous); try await arrived(previous)
    print("TREE NAVIGATION PASSED: parent Back, descendant Forward, direct jumps, Logitech gestures, rapid clicks, refresh, branch changes, selected child, failed-read recovery, matching menu states.")
}
