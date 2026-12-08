import Foundation

/// Back climbs the directory tree. Forward retraces only the levels backed out of.
/// Copy this value before requesting a listing; commit it only if that read succeeds.
public struct FolderNavigation: Sendable {
    public private(set) var current: URL?
    private var descendants: [URL] = []
    public var canGoBack: Bool { current.map { $0.path != "/" } ?? false }
    public var canGoForward: Bool { !descendants.isEmpty }
    public init() {}

    public mutating func visit(_ url: URL) {
        let destination = url.standardizedFileURL
        guard current?.path != destination.path else { return }
        current = destination
        descendants.removeAll(keepingCapacity: true)
    }
    public mutating func back() -> URL? {
        guard canGoBack, let current else { return nil }
        descendants.append(current)
        let parent = current.deletingLastPathComponent().standardizedFileURL
        self.current = parent
        return parent
    }
    public mutating func forward() -> URL? {
        guard let child = descendants.popLast() else { return nil }
        current = child
        return child
    }
}
