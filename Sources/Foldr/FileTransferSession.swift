import AppKit
import FoldrCore

/// Coalesce worker notifications without queuing a main-thread task per file.
final class FileTransferReporter: @unchecked Sendable {
    private let lock = NSLock()
    private var latest: FileTransferUpdate?
    private var changes: [URL: FileTransferChange] = [:]
    private var scheduled = false
    var onReady: (@MainActor @Sendable () -> Void)?
    func report(_ update: FileTransferUpdate) {
        lock.lock()
        latest = update
        for change in update.changes { changes[change.url] = change }
        let enqueue = !scheduled; scheduled = true
        lock.unlock()
        if enqueue { DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in self?.onReady?() } }
    }
    func drain() -> (FileTransferUpdate, [FileTransferChange])? {
        lock.lock(); defer { lock.unlock() }
        guard let update = latest else { return nil }
        let batch = Array(changes.values)
        latest = nil; changes.removeAll(keepingCapacity: true); scheduled = false
        return (update, batch)
    }
}

@MainActor
final class FileTransferSession {
    let reporter = FileTransferReporter()
    let directories: Set<String>
    let panes: [BrowserPaneController]
    private weak var workspace: BrowserWindowController?
    private let destination: URL
    private let moving: Bool
    private var changes: [URL: FileTransferChange] = [:]
    private var pendingDestination: URL?
    private var finished = false
    private(set) var wasCancelled = false

    init(sources: [URL], destination: URL, moving: Bool, panes: [BrowserPaneController], workspace: BrowserWindowController) {
        self.destination = destination; self.moving = moving; self.panes = panes; self.workspace = workspace
        directories = Set((moving ? sources.map { $0.deletingLastPathComponent().path } : []) + [destination.path])
        reporter.onReady = { [weak self] in self?.drain() }
        workspace.fileTransfers.append(self)
        let initial = FileTransferUpdate(phase: .preparing, completed: 0, total: Set(sources).count)
        for pane in panes { pane.transferProgress.show(initial, moving: moving, destination: destination) }
    }

    func overlay(in directory: URL) -> [FileTransferChange] {
        drain()
        var result = changes.values.filter { $0.url.deletingLastPathComponent().path == directory.path }
        // A copy can create its target before its contents are complete. Avoid
        // feeding partially written images to previews during navigation.
        if let pendingDestination, pendingDestination.deletingLastPathComponent().path == directory.path {
            result.append(.remove(pendingDestination.standardizedFileURL))
        }
        return result
    }

    private func drain() {
        guard !finished, let (update, batch) = reporter.drain() else { return }
        pendingDestination = update.pendingDestination
        if update.phase == .cancelled { wasCancelled = true }
        for change in batch { changes[change.url] = change }
        for pane in panes { pane.transferProgress.show(update, moving: moving, destination: destination) }
        for pane in workspace?.allPanes ?? [] { pane.applyTransferChanges(batch) }
    }

    func finish() {
        drain(); finished = true
        for pane in panes { pane.transferProgress.finish() }
        workspace?.fileTransfers.removeAll { $0 === self }
        // Reconcile once at the end, including rollback failures or metadata
        // reads that failed, and any other open view of an affected directory.
        for pane in workspace?.allPanes ?? [] where !panes.contains(where: { $0 === pane }) {
            pane.reconcileTransfer(in: directories)
        }
    }
}
