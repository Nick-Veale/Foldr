import Foundation

public enum FileTransferChange: Sendable {
    case put(FileEntry)
    case remove(URL)
    public var url: URL { switch self { case .put(let entry): return entry.url; case .remove(let url): return url } }

    public static func applying(_ changes: [FileTransferChange], to entries: [FileEntry], in directory: URL, showHidden: Bool) -> [FileEntry] {
        var byURL = Dictionary(uniqueKeysWithValues: entries.map { ($0.url, $0) })
        for change in changes where change.url.deletingLastPathComponent().path == directory.path {
            switch change {
            case .put(let entry):
                if showHidden || !entry.name.hasPrefix(".") { byURL[entry.url] = entry }
            case .remove(let url): byURL.removeValue(forKey: url)
            }
        }
        return Array(byURL.values)
    }
}

public struct FileTransferUpdate: Sendable {
    public enum Phase: Sendable { case preparing, transferring, rollingBack, waitingForDecision, cancelled }
    public let phase: Phase
    public let completed: Int
    public let total: Int
    public let failed: Int
    public let skipped: Int
    public let currentItem: URL?
    public let pendingDestination: URL?
    public let changes: [FileTransferChange]

    public init(phase: Phase = .transferring, completed: Int, total: Int, failed: Int = 0, skipped: Int = 0,
                currentItem: URL? = nil, pendingDestination: URL? = nil, changes: [FileTransferChange] = []) {
        self.phase = phase; self.completed = completed; self.total = total; self.failed = failed; self.skipped = skipped
        self.currentItem = currentItem; self.pendingDestination = pendingDestination; self.changes = changes
    }

    // Metadata is captured on the transfer worker, only after the operation
    // succeeds. Observers never need to stat files on the UI thread.
    static func changes(from source: URL, to target: URL, move: Bool) -> [FileTransferChange] {
        var changes: [FileTransferChange] = move ? [.remove(source.standardizedFileURL)] : []
        if let entry = try? FileEntry(url: target) { changes.append(.put(entry)) }
        return changes
    }
}

public struct FileTransferResult: Sendable {
    public let urls: [URL]
    public let errors: [String]
    public let skipped: Int
    public let cancelled: Bool
}

extension FileSystem {
    /// Clipboard transfers retain successful items when another item fails.
    /// Progress is per top-level item, not an estimate of bytes transferred.
    public static func transferSelection(_ sources: [URL], into directory: URL, move: Bool = false,
                                         resolveConflict: ((CopyConflict) -> CopyConflictDecision)? = nil,
                                         progress: ((FileTransferUpdate) -> Void)? = nil) -> FileTransferResult {
        transferSelection(sources, into: directory, move: move, resolveConflict: resolveConflict, progress: progress) { source, folder, move, starting in
            try transfer(source, into: folder, move: move, willTransfer: starting)
        }
    }

    static func transferSelection(_ sources: [URL], into directory: URL, move: Bool,
                                  resolveConflict: ((CopyConflict) -> CopyConflictDecision)? = nil,
                                  progress: ((FileTransferUpdate) -> Void)?,
                                  transfer: (URL, URL, Bool, (URL) -> Void) throws -> URL) -> FileTransferResult {
        let unique = Array(Set(sources.map(\.standardizedFileURL))).sorted { $0.path < $1.path }
        var urls: [URL] = [], errors: [String] = []
        var skipped = 0, cancelled = false
        var remainingConflictAction: CopyConflictAction?
        progress?(.init(phase: .preparing, completed: 0, total: unique.count))
        for source in unique {
            progress?(.init(completed: urls.count, total: unique.count, failed: errors.count, skipped: skipped, currentItem: source))
            do {
                let starting: (URL) -> Void = { target in
                    progress?(.init(completed: urls.count, total: unique.count, failed: errors.count, skipped: skipped,
                                    currentItem: source, pendingDestination: target))
                }
                let target: URL?
                if !move, let resolveConflict {
                    target = try copyResolvingConflicts(source, into: directory, resolve: { conflict in
                        if let remainingConflictAction { return remainingConflictAction }
                        progress?(.init(phase: .waitingForDecision, completed: urls.count, total: unique.count,
                                        failed: errors.count, skipped: skipped, currentItem: source))
                        let decision = resolveConflict(conflict)
                        if decision.applyToAll && decision.action != .cancel { remainingConflictAction = decision.action }
                        progress?(.init(completed: urls.count, total: unique.count, failed: errors.count, skipped: skipped, currentItem: source))
                        return decision.action
                    }, willTransfer: starting)
                } else { target = try transfer(source, directory, move, starting) }
                guard let target else {
                    skipped += 1
                    progress?(.init(completed: urls.count, total: unique.count, failed: errors.count, skipped: skipped))
                    continue
                }
                urls.append(target)
                progress?(.init(completed: urls.count, total: unique.count, failed: errors.count, skipped: skipped,
                                changes: FileTransferUpdate.changes(from: source, to: target, move: move)))
            } catch CopyConflictFailure.cancelled {
                cancelled = true
                progress?(.init(phase: .cancelled, completed: urls.count, total: unique.count, failed: errors.count, skipped: skipped))
                break
            } catch {
                errors.append("\(source.lastPathComponent): \(error.localizedDescription)")
                progress?(.init(completed: urls.count, total: unique.count, failed: errors.count, skipped: skipped))
            }
        }
        return FileTransferResult(urls: urls, errors: errors, skipped: skipped, cancelled: cancelled)
    }
}
