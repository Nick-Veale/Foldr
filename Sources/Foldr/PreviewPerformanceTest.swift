import AppKit
import FoldrCore

/// Read-only probe: no screenshots, exports, file operations, or preference writes.
@MainActor
func runPreviewPerformanceTest(_ pane: BrowserPaneController, directory: URL, childName: String) async throws {
    func waitFor(_ url: URL) async throws {
        let deadline = Date().addingTimeInterval(45)
        while pane.isLoading || pane.currentDirectory.path != url.path {
            if Date() > deadline { throw SmokeFailure.failed("Performance probe timed out reading folder") }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
    }
    var lastTick = ProcessInfo.processInfo.systemUptime, largestGap: TimeInterval = 0
    let heartbeat = DispatchSource.makeTimerSource(queue: .main)
    heartbeat.schedule(deadline: .now(), repeating: .milliseconds(10))
    heartbeat.setEventHandler {
        let now = ProcessInfo.processInfo.systemUptime
        largestGap = max(largestGap, now - lastTick); lastTick = now
    }
    heartbeat.resume(); defer { heartbeat.cancel() }
    var listingUpdates = 0
    pane.onListingReady = { listingUpdates += 1 }
    defer { pane.onListingReady = nil }
    pane.window?.setContentSize(NSSize(width: 1152, height: 760))
    pane.setViewMode(.photos, persist: false)
    let start = ProcessInfo.processInfo.systemUptime
    pane.navigate(directory)
    try await waitFor(directory)
    let listed = ProcessInfo.processInfo.systemUptime
    // Explicitly retain a small visible-sized sample as well: macOS can stop
    // displaying collection items when the desktop is locked or occluded.
    var parentTickets = pane.entries.filter(\.isImage).prefix(12).map {
        ThumbnailPipeline.shared.request($0, pixels: 320) { _ in }
    }
    defer { parentTickets.forEach { $0.cancel() } }
    print("PERF listing_ms=\(Int((listed-start)*1000)) items=\(pane.entries.count) visible=\(pane.grid.collection.visibleItems().count) pending=\(ThumbnailPipeline.shared.pendingCount)"); fflush(stdout)
    guard let row = pane.entries.firstIndex(where: { $0.name == childName && $0.isBrowsable }) else { throw SmokeFailure.failed("Performance probe child folder missing") }
    let child = pane.entries[row].url, expected = listed + 0.35
    var dispatched: TimeInterval = 0
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
        dispatched = ProcessInfo.processInfo.systemUptime
        print("PERF requesting_navigation pending=\(ThumbnailPipeline.shared.pendingCount) refreshing=\(pane.isLoading)"); fflush(stdout)
        parentTickets.forEach { $0.cancel() }; parentTickets.removeAll()
        pane.table.selectRowIndexes([row], byExtendingSelection: false)
        pane.openSelected()
    }
    try await waitFor(child)
    let arrived = ProcessInfo.processInfo.systemUptime
    pane.window?.contentView?.layoutSubtreeIfNeeded()
    print("PERF arrived items=\(pane.entries.count) visible=\(pane.grid.collection.visibleItems().count) hidden=\(pane.grid.isHiddenOrHasHiddenAncestor) pending=\(ThumbnailPipeline.shared.pendingCount)"); fflush(stdout)
    let previewStart = ProcessInfo.processInfo.systemUptime
    var sampleCompleted = 0, sampleSucceeded = 0, firstPreview: TimeInterval?
    let sample = pane.entries.filter(\.isImage).prefix(12)
    let tickets = sample.map { entry in
        ThumbnailPipeline.shared.request(entry, pixels: 320) { result in
            sampleCompleted += 1
            if result != nil { sampleSucceeded += 1; if firstPreview == nil { firstPreview = ProcessInfo.processInfo.systemUptime } }
        }
    }
    defer { tickets.forEach { $0.cancel() } }
    let deadline = Date().addingTimeInterval(45)
    while sampleCompleted < sample.count && Date() < deadline {
        try await Task.sleep(nanoseconds: 10_000_000)
    }
    print("PERF navigation_ms=\(Int((arrived-dispatched)*1000)) input_delay_ms=\(Int(max(0,dispatched-expected)*1000)) first_preview_ms=\(firstPreview.map { Int(($0-previewStart)*1000) } ?? -1) previews_ms=\(Int((ProcessInfo.processInfo.systemUptime-previewStart)*1000)) previews_succeeded=\(sampleSucceeded)/\(sample.count) largest_ui_gap_ms=\(Int(largestGap*1000)) decoded=\(ThumbnailPipeline.shared.decodeCount) disk_hits=\(ThumbnailPipeline.shared.diskHitCount) pending=\(ThumbnailPipeline.shared.pendingCount)")
    fflush(stdout)
    print("PERF listing_updates=\(listingUpdates) loading=\(pane.isLoading) visible=\(pane.grid.collection.visibleItems().count)"); fflush(stdout)
}
