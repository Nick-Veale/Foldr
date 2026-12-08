import Foundation

public struct GroupSelectionError: LocalizedError {
    public let message: String
    public var errorDescription: String? { message }
}

extension FileSystem {
    public static func groupSelection(_ sources: [URL], named name: String, in directory: URL) throws -> URL {
        try groupSelection(sources, named: name, in: directory, move: { try FileManager.default.moveItem(at: $0, to: $1) })
    }
    static func groupSelection(_ sources: [URL], named name: String, in directory: URL, move: (URL, URL) throws -> Void) throws -> URL {
        try validateName(name)
        let unique = Array(Set(sources.map(\.standardizedFileURL))).sorted { $0.path < $1.path }
        guard !unique.isEmpty else { throw GroupSelectionError(message: "Select at least one item first.") }
        let parent = directory.resolvingSymlinksInPath().standardizedFileURL
        for source in unique {
            guard source.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL.path == parent.path, exists(source) else {
                throw GroupSelectionError(message: "Every selected item must still exist in the current folder. Nothing was moved.")
            }
        }
        let folder = try createFolder(named: name, in: directory)
        var moved: [(URL, URL)] = []
        do {
            for source in unique {
                let target = folder.appendingPathComponent(source.lastPathComponent)
                try move(source, target); moved.append((source, target))
            }
            return folder
        } catch {
            var stranded: [String] = []
            for (original, target) in moved.reversed() {
                do {
                    guard !exists(original) else { throw FileOperationError.alreadyExists(original.lastPathComponent) }
                    try move(target, original)
                } catch { stranded.append(target.path) }
            }
            // Never remove a non-empty folder, even if something else wrote into it.
            if (try? FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty) == true { try? FileManager.default.removeItem(at: folder) }
            let detail = stranded.isEmpty ? "Moved items were returned to their original locations." : "These items remain in the new folder:\n" + stranded.joined(separator: "\n")
            throw GroupSelectionError(message: "Couldn't group the selection: \(error.localizedDescription)\n\n\(detail)")
        }
    }
}
