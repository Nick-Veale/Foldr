import AppKit
import FoldrCore

@MainActor
func runTransferProgressSmokeTest(_ workspace: BrowserWindowController) async throws {
    func check(_ value: @autoclosure () -> Bool, _ message: String) throws {
        if !value() { throw SmokeFailure.failed(message) }
    }
    func until(_ message: String, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(12)
        while !condition() {
            if Date() > deadline { throw SmokeFailure.failed("Timed out: \(message)") }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }
    let fm = FileManager.default, originalTab = workspace.activeTab!
    let root = fm.temporaryDirectory.appendingPathComponent("FoldrTransferUI-\(UUID().uuidString)")
    try fm.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: root) }
    let from = try FileSystem.createFolder(named: "Source", in: root)
    let to = try FileSystem.createFolder(named: "Destination", in: root)
    let other = try FileSystem.createFolder(named: "Elsewhere", in: root)
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 16, pixelsHigh: 16, bitsPerSample: 8,
                                  samplesPerPixel: 3, hasAlpha: false, isPlanar: false, colorSpaceName: .deviceRGB,
                                  bytesPerRow: 0, bitsPerPixel: 0)!
    let jpeg = bitmap.representation(using: .jpeg, properties: [:])!
    let names = ["a.jpg", "a.raf", "b.jpg", "b.raf"]
    let sources = names.map { from.appendingPathComponent($0) }
    for url in sources { try jpeg.write(to: url) }
    let seed = to.appendingPathComponent("seed.jpg"); try jpeg.write(to: seed)
    workspace.newTab(); let tab = workspace.activeTab!, destination = workspace.activePane!
    workspace.newPane(); let mirror = workspace.activePane!
    defer { workspace.selectTab(originalTab); workspace.closeTab(tab) }
    destination.setViewMode(.photos, persist: false); mirror.setViewMode(.tiles, persist: false)
    destination.navigate(to); mirror.navigate(to)
    try await until("destination panes") { !destination.isLoading && !mirror.isLoading && destination.entries.count == 1 && mirror.entries.count == 1 }
    workspace.activate(destination); destination.table.selectRowIndexes([0], byExtendingSelection: false)
    let gates = (0..<4).map { _ in DispatchSemaphore(value: 0) }
    defer { gates.forEach { $0.signal() } }
    var success: Bool?
    destination.transferFiles(sources, into: to, move: false, work: { reporter in
        let result = FileSystem.transferSelection(sources, into: to, progress: { update in
            if let target = update.pendingDestination, let current = update.currentItem,
               let index = names.firstIndex(of: current.lastPathComponent) {
                // Model a target that already exists while a slow copy is writing.
                try? Data("partial".utf8).write(to: target)
                reporter.report(update)
                _ = gates[index].wait(timeout: .now() + 10)
                try? FileManager.default.removeItem(at: target)
            } else { reporter.report(update) }
        })
        return (result.urls, result.errors)
    }, completion: { success = $0 })
    try check(destination.transferProgress.isWorking && !destination.transferProgress.isHidden, "Transfer indicator appears immediately")
    try await until("first pending copy") { destination.transferProgress.detail.stringValue.contains("a.jpg") }
    try check(destination.entries.map(\.name) == ["seed.jpg"], "Partial image is not added to the grid")
    destination.navigate(other)
    try await until("navigate during copy") { !destination.isLoading && destination.currentDirectory.path == other.path }
    try check(destination.transferProgress.isWorking, "Progress survives navigation")
    destination.navigate(to)
    try await until("return during partial copy") { !destination.isLoading && destination.currentDirectory.path == to.path }
    try check(destination.entries.map(\.name) == ["seed.jpg"], "Navigation excludes the currently incomplete target")
    destination.table.selectRowIndexes([0], byExtendingSelection: false)
    workspace.window?.contentView?.layoutSubtreeIfNeeded()
    try await until("existing thumbnail view") { destination.grid.collection.item(at: IndexPath(item: 0, section: 0)) != nil }
    let seedTile = destination.grid.collection.item(at: IndexPath(item: 0, section: 0))!
    gates[0].signal()
    try await until("first image visible before second finishes") {
        destination.transferProgress.completed == 1 && destination.entries.map(\.name) == ["a.jpg", "seed.jpg"] && mirror.entries.count == 2
    }
    try check(destination.isPerformingOperation && success == nil, "Files arrive while the operation is still running")
    try check(destination.selectedEntries.map(\.url) == [seed], "Live inserts preserve selection by file identity")
    try check(destination.grid.collection.item(at: IndexPath(item: 1, section: 0)) === seedTile, "Existing thumbnail views are retained")
    gates[1].signal()
    try await until("RAW companion arrives") { destination.transferProgress.completed == 2 && mirror.entries.count == 3 }
    try check(destination.entries.map(\.name) == ["a.jpg", "seed.jpg"], "Photos still groups RAW companions during a transfer")
    gates[2].signal()
    try await until("second image arrives") { destination.transferProgress.completed == 3 && destination.entries.count == 3 && mirror.entries.count == 4 }
    gates[3].signal()
    try await until("copy finishes") { success != nil && !destination.isLoading && !mirror.isLoading && !destination.isPerformingOperation }
    try check(success == true && !destination.transferProgress.isWorking && destination.transferProgress.isHidden, "Progress clears after completion")
    try check(mirror.entries.count == 5 && destination.entries.count == 3, "Both views reconcile completed contents")
    try check(sources.allSatisfy { FileSystem.exists($0) }, "Copy preserves every source")

    // Force a collision after preflight and pause rollback to verify its UI and
    // removal of files that were already displayed in the destination.
    let moveFrom = try FileSystem.createFolder(named: "MoveSource", in: root)
    let moveTo = try FileSystem.createFolder(named: "MoveDestination", in: root)
    let first = moveFrom.appendingPathComponent("a.jpg"), second = moveFrom.appendingPathComponent("b.jpg")
    try jpeg.write(to: first); try jpeg.write(to: second)
    mirror.setViewMode(.list, persist: false)
    destination.navigate(moveTo); mirror.navigate(moveFrom)
    try await until("move panes") { !destination.isLoading && !mirror.isLoading && destination.entries.isEmpty && mirror.entries.count == 2 }
    let secondGate = DispatchSemaphore(value: 0), rollbackGate = DispatchSemaphore(value: 0)
    defer { secondGate.signal(); rollbackGate.signal() }
    success = nil
    destination.transferFiles([first, second], into: moveTo, move: true, work: { reporter in
        let moved = try FileSystem.moveSelection([first, second], into: moveTo, progress: { update in
            reporter.report(update)
            if update.phase == .transferring && update.currentItem == second {
                _ = secondGate.wait(timeout: .now() + 10)
                try? Data("keep collision".utf8).write(to: moveTo.appendingPathComponent("b.jpg"))
            }
            if update.phase == .rollingBack && update.pendingDestination == first {
                _ = rollbackGate.wait(timeout: .now() + 10)
            }
        })
        return (moved, [])
    }, completion: { success = $0 })
    try await until("first moved image is visible") { destination.entries.count == 1 && mirror.entries.map(\.name) == ["b.jpg"] }
    secondGate.signal()
    try await until("rollback shown") { destination.transferProgress.title.stringValue.contains("Restoring") }
    rollbackGate.signal()
    try await until("rollback reconciled") { success != nil && !destination.isLoading && !mirror.isLoading && mirror.entries.count == 2 && destination.entries.count == 1 }
    try check(success == false && destination.entries.map(\.name) == ["b.jpg"], "Rollback removes the completed move without replacing the collision")
    try check(FileSystem.exists(first) && FileSystem.exists(second), "Rollback restores original files")
    let collisionContents = try String(contentsOf: moveTo.appendingPathComponent("b.jpg"), encoding: .utf8)
    try check(collisionContents == "keep collision", "Concurrent destination file survives")
    try check(workspace.fileTransfers.isEmpty && !destination.transferProgress.isWorking, "Failed transfers release progress state")

    let burstSource = try FileSystem.createFolder(named: "BurstSource", in: root)
    let burstDestination = try FileSystem.createFolder(named: "BurstDestination", in: root)
    let burst = (0..<512).map { burstSource.appendingPathComponent(String(format: "Image-%04d.jpg", $0)) }
    for url in burst { try jpeg.write(to: url) }
    destination.navigate(burstDestination); mirror.navigate(burstDestination)
    try await until("empty burst destination") { !destination.isLoading && !mirror.isLoading && destination.entries.isEmpty && mirror.entries.isEmpty }
    let burstGate = DispatchSemaphore(value: 0)
    defer { burstGate.signal() }
    success = nil
    destination.transferFiles(burst, into: burstDestination, move: false, work: { reporter in
        let result = FileSystem.transferSelection(burst, into: burstDestination, progress: { update in
            reporter.report(update)
            if update.completed == 256 && update.pendingDestination != nil { _ = burstGate.wait(timeout: .now() + 10) }
        })
        return (result.urls, result.errors)
    }, completion: { success = $0 })
    try await until("half of large batch displayed") { destination.entries.count == 256 && mirror.entries.count == 256 && destination.transferProgress.completed == 256 }
    try check(success == nil && destination.isPerformingOperation, "Large batch appears before completion")
    try check(destination.grid.collection.visibleItems().count < 256, "Large batch keeps offscreen images virtualized")
    burstGate.signal()
    try await until("large batch complete") { success != nil && !destination.isLoading && !mirror.isLoading && destination.entries.count == 512 && mirror.entries.count == 512 }
    try check(success == true && workspace.fileTransfers.isEmpty, "Large batch finishes with no lost updates")
    print("TRANSFER PROGRESS UI PASSED: immediate progress, paused copies, 512-file batch, retained tiles/selection, grouped RAWs, live List/Tiles/Photos, navigation, partial-file exclusion, and rollback reconciliation.")
}
