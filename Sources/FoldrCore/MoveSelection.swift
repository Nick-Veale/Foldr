import Foundation

public struct MoveSelectionError: LocalizedError {
    public let message: String
    public var errorDescription: String? { message }
}

extension FileSystem {
    /// Check the whole selection before moving. If a later move fails, return
    /// completed items to their original locations without overwriting anything.
    public static func moveSelection(_ sources: [URL], into directory: URL) throws -> [URL] {
        try moveSelection(sources, into: directory) { source, target in
            _ = try transfer(source, into: target.deletingLastPathComponent(), move: true)
        }
    }

    static func moveSelection(_ sources: [URL], into directory: URL, move: (URL, URL) throws -> Void) throws -> [URL] {
        let unique = Array(Set(sources.map(\.standardizedFileURL))).sorted { $0.path < $1.path }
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
                try move(source, target)
                moved.append((source, target))
            }
            return moved.map(\.target)
        } catch {
            var stranded: [String] = []
            for item in moved.reversed() {
                do {
                    guard !exists(item.original) else { throw FileOperationError.alreadyExists(item.original.lastPathComponent) }
                    try move(item.target, item.original)
                } catch { stranded.append(item.target.path) }
            }
            let detail = stranded.isEmpty ? "Completed moves were returned to their original locations." : "These items remain at the destination:\n" + stranded.joined(separator: "\n")
            throw MoveSelectionError(message: "Couldn't move the selection: \(error.localizedDescription)\n\n\(detail)")
        }
    }
}
