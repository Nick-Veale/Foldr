import Foundation

public struct MoveSelectionError: LocalizedError {
    public let message: String
    public var errorDescription: String? { message }
}

extension FileSystem {
    /// Check the whole selection before moving. If a later move fails, return
    /// completed items to their original locations without overwriting anything.
    public static func moveSelection(_ sources: [URL], into directory: URL, progress: ((FileTransferUpdate) -> Void)? = nil) throws -> [URL] {
        try moveSelection(sources, into: directory, progress: progress) { source, target in
            _ = try transfer(source, into: target.deletingLastPathComponent(), move: true)
        }
    }

    static func moveSelection(_ sources: [URL], into directory: URL, progress: ((FileTransferUpdate) -> Void)? = nil, move: (URL, URL) throws -> Void) throws -> [URL] {
        let unique = Array(Set(sources.map(\.standardizedFileURL))).sorted { $0.path < $1.path }
        progress?(.init(phase: .preparing, completed: 0, total: unique.count))
        guard !unique.isEmpty else { throw MoveSelectionError(message: "Select at least one item to move.") }
        let destination = directory.resolvingSymlinksInPath().standardizedFileURL
        let values = try destination.resourceValues(forKeys: [.isDirectoryKey, .volumeSupportsCaseSensitiveNamesKey])
        guard values.isDirectory == true else { throw FileOperationError.notDirectory }
        var names = Set<String>()
        for source in unique {
            guard exists(source) else { throw MoveSelectionError(message: "“\(source.lastPathComponent)” no longer exists. Nothing was moved.") }
            let parent = source.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
            guard parent.path != destination.path else { throw FileOperationError.sameLocation }
            let entry = try FileEntry(url: source)
            if entry.isDirectory && !entry.isSymbolicLink {
                let path = source.resolvingSymlinksInPath().standardizedFileURL.path
                guard destination.path != path, !destination.path.hasPrefix(path == "/" ? "/" : path + "/") else { throw FileOperationError.recursiveCopy }
            }
            let name = source.lastPathComponent
            let key = values.volumeSupportsCaseSensitiveNames == true ? name : name.lowercased()
            guard names.insert(key).inserted, !exists(directory.appendingPathComponent(name)) else { throw FileOperationError.alreadyExists(name) }
        }
        var moved: [(original: URL, target: URL)] = []
        do {
            for source in unique {
                let target = directory.appendingPathComponent(source.lastPathComponent)
                progress?(.init(completed: moved.count, total: unique.count, currentItem: source, pendingDestination: target))
                try move(source, target)
                moved.append((source, target))
                progress?(.init(completed: moved.count, total: unique.count,
                                changes: FileTransferUpdate.changes(from: source, to: target, move: true)))
            }
            return moved.map(\.target)
        } catch {
            var stranded: [String] = []
            var remaining = moved.count
            progress?(.init(phase: .rollingBack, completed: remaining, total: unique.count))
            for item in moved.reversed() {
                do {
                    progress?(.init(phase: .rollingBack, completed: remaining, total: unique.count,
                                    currentItem: item.target, pendingDestination: item.original))
                    guard !exists(item.original) else { throw FileOperationError.alreadyExists(item.original.lastPathComponent) }
                    try move(item.target, item.original)
                    remaining -= 1
                    progress?(.init(phase: .rollingBack, completed: remaining, total: unique.count,
                                    changes: FileTransferUpdate.changes(from: item.target, to: item.original, move: true)))
                } catch { stranded.append(item.target.path) }
            }
            let detail = stranded.isEmpty ? "Completed moves were returned to their original locations." : "These items remain at the destination:\n" + stranded.joined(separator: "\n")
            throw MoveSelectionError(message: "Couldn't move the selection: \(error.localizedDescription)\n\n\(detail)")
        }
    }
}
