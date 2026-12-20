import Foundation

public enum CopyConflictAction: Sendable { case replace, skip, cancel }

public struct CopyConflictDecision: Sendable {
    public let action: CopyConflictAction
    public let applyToAll: Bool
    public init(_ action: CopyConflictAction, applyToAll: Bool = false) {
        self.action = action; self.applyToAll = applyToAll
    }
}

public struct CopyConflict: Sendable {
    public let source: FileEntry
    public let destination: URL
    public let existing: FileEntry?
    public let isSameItem: Bool
}

enum CopyConflictFailure: LocalizedError {
    case cancelled, sourceInsideDestination, destinationChanged, recoveryRequired(URL, String), cleanupRequired(URL, String)
    var errorDescription: String? {
        switch self {
        case .cancelled: return "Copy cancelled."
        case .sourceInsideDestination: return "The existing folder contains the item being copied, so it cannot be replaced."
        case .destinationChanged: return "The destination changed while the copy was being prepared. It was not replaced. Try copying again."
        case .recoveryRequired(let backup, let reason):
            return "The replacement could not be finished: \(reason)\nThe previous item is saved at:\n\(backup.path)"
        case .cleanupRequired(let folder, let reason):
            return "The new copy was installed, but temporary replacement files could not be removed: \(reason)\n\(folder.path)"
        }
    }
}

/// Namespace operations are injectable so failure/restore paths can be checked
/// without relying on disk-full conditions or permissions on a user's files.
struct CopyFileOperations {
    var copy: (URL, URL) throws -> Void = { try FileManager.default.copyItem(at: $0, to: $1) }
    var move: (URL, URL) throws -> Void = { try FileManager.default.moveItem(at: $0, to: $1) }
    var remove: (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) }
}

private struct CopyItemVersion: Equatable {
    let device: UInt64?
    let inode: UInt64?
    let size: UInt64?
    let type: String?
    let modified: Date?
    let created: Date?
    init(_ url: URL) throws {
        // attributesOfItem inspects the link itself, including dangling links.
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        device = (attributes[.systemNumber] as? NSNumber)?.uint64Value
        inode = (attributes[.systemFileNumber] as? NSNumber)?.uint64Value
        size = (attributes[.size] as? NSNumber)?.uint64Value
        type = (attributes[.type] as? FileAttributeType)?.rawValue
        modified = attributes[.modificationDate] as? Date
        created = attributes[.creationDate] as? Date
    }
}

extension FileSystem {
    static func copyResolvingConflicts(_ source: URL, into directory: URL,
                                      resolve: (CopyConflict) -> CopyConflictAction,
                                      willTransfer: (URL) -> Void,
                                      operations: CopyFileOperations = .init()) throws -> URL? {
        let fm = FileManager.default
        let folder = directory.resolvingSymlinksInPath().standardizedFileURL
        guard try folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else { throw FileOperationError.notDirectory }
        let entry = try FileEntry(url: source)
        let resolvedSource = source.resolvingSymlinksInPath().standardizedFileURL
        if entry.isDirectory && !entry.isSymbolicLink {
            let prefix = resolvedSource.path == "/" ? "/" : resolvedSource.path + "/"
            guard folder.path != resolvedSource.path, !folder.path.hasPrefix(prefix) else { throw FileOperationError.recursiveCopy }
        }
        let sameItem = source.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL.path == folder.path
        let target = directory.appendingPathComponent(source.lastPathComponent)
        if !exists(target) {
            willTransfer(target)
            do { try operations.copy(source, target); return target }
            catch {
                // A target created after our check still needs a decision.
                let nsError = error as NSError
                guard nsError.domain == NSCocoaErrorDomain, nsError.code == CocoaError.fileWriteFileExists.rawValue, exists(target) else { throw error }
            }
        }
        let existing = try? FileEntry(url: target)
        if !sameItem, existing?.isDirectory == true && existing?.isSymbolicLink == false {
            let existingPath = target.resolvingSymlinksInPath().standardizedFileURL.path
            guard resolvedSource.path != existingPath, !resolvedSource.path.hasPrefix(existingPath + "/") else {
                throw CopyConflictFailure.sourceInsideDestination
            }
        }
        let approvedVersion = try CopyItemVersion(target)
        switch resolve(CopyConflict(source: entry, destination: target, existing: existing, isSameItem: sameItem)) {
        case .skip: return nil
        case .cancel: throw CopyConflictFailure.cancelled
        case .replace: break
        }
        // Replacing an item with itself is a no-op; never remove the source.
        if sameItem { return target }

        // Copy once to a private sibling staging directory. The original remains
        // readable until the entire incoming file/folder has been copied.
        let stage = directory.appendingPathComponent(".foldr-copy-\(UUID().uuidString)", isDirectory: true)
        let incoming = stage.appendingPathComponent("incoming"), backup = stage.appendingPathComponent("previous")
        willTransfer(stage) // Hide only our staging directory; retain the old preview.
        try fm.createDirectory(at: stage, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        var cleanupOnExit = true
        defer { if cleanupOnExit { try? operations.remove(stage) } }
        try operations.copy(source, incoming)
        guard (try? CopyItemVersion(target)) == approvedVersion else { throw CopyConflictFailure.destinationChanged }
        try operations.move(target, backup)
        do {
            guard try CopyItemVersion(backup) == approvedVersion else { throw CopyConflictFailure.destinationChanged }
            // moveItem refuses a target created concurrently during the swap.
            try operations.move(incoming, target)
        } catch {
            let failure = error
            do {
                guard !exists(target) else { throw FileOperationError.alreadyExists(target.lastPathComponent) }
                try operations.move(backup, target)
            } catch {
                cleanupOnExit = false
                throw CopyConflictFailure.recoveryRequired(backup, failure.localizedDescription)
            }
            throw failure
        }
        do { try operations.remove(stage); cleanupOnExit = false }
        catch { cleanupOnExit = false; throw CopyConflictFailure.cleanupRequired(stage, error.localizedDescription) }
        return target
    }
}
