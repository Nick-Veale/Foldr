import Foundation

/// Generates text only. Foldr never executes these commands on the user's files.
public struct RawCleanupCommands: Sendable {
    public let directory: URL
    public let preview: String
    public let removal: String
    public init(directory: URL) {
        self.directory = directory.standardizedFileURL
        let quoted = "'" + self.directory.path.replacingOccurrences(of: "'", with: "'\\''") + "'"
        // A subshell anchors the command without changing the user's terminal cwd.
        // && prevents find running anywhere else if cd fails; -P keeps symlinked
        // subfolders outside the traversal, and -type f excludes links/directories.
        let prefix = "(cd -- \(quoted) && /usr/bin/find -P . -type f -iname '*.raf' "
        preview = prefix + "-print)"
        removal = prefix + "-delete)"
    }
}
