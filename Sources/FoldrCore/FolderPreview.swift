import Foundation

public struct FolderPreviewItem: Sendable {
    public let url: URL
    public let name: String
    public let isDirectory: Bool
    public let isPackage: Bool
    public let isSymbolicLink: Bool
    public var isFolder: Bool { isDirectory && !isPackage && !isSymbolicLink }
}

/// A shallow, bounded sample. No file contents, sizes, thumbnails, or recursive
/// totals are read. The caller must run this on a background worker.
public struct FolderPreviewSnapshot: Sendable {
    public static let itemLimit = 200
    public let items: [FolderPreviewItem]
    public let truncated: Bool

    public static func read(_ directory: URL, showHidden: Bool = false, limit: Int = itemLimit,
                            isCancelled: () -> Bool = { false }) throws -> FolderPreviewSnapshot {
        guard !isCancelled() else { throw CancellationError() }
        var failure: Error?
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey]
        var options: FileManager.DirectoryEnumerationOptions = [.skipsSubdirectoryDescendants, .skipsPackageDescendants]
        if !showHidden { options.insert(.skipsHiddenFiles) }
        // The selected folder may itself be a link. Resolve only that root on
        // this worker; child links remain leaf rows and are never traversed.
        let root = directory.resolvingSymlinksInPath()
        guard !isCancelled() else { throw CancellationError() }
        guard let enumeration = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys, options: options,
            errorHandler: { _, error in failure = error; return false }) else { throw FileOperationError.notDirectory }
        var items: [FolderPreviewItem] = [], truncated = false
        let maximum = max(1, limit)
        while let url = enumeration.nextObject() as? URL {
            guard !isCancelled() else { throw CancellationError() }
            if items.count == maximum { truncated = true; break }
            // These basic properties are prefetched by the directory enumerator.
            // Never resolve child links or open a child to classify it.
            let values = try? url.resourceValues(forKeys: Set(keys))
            let childURL = directory.appendingPathComponent(url.lastPathComponent, isDirectory: values?.isDirectory ?? false).standardizedFileURL
            items.append(FolderPreviewItem(url: childURL, name: url.lastPathComponent,
                isDirectory: values?.isDirectory ?? false, isPackage: values?.isPackage ?? false,
                isSymbolicLink: values?.isSymbolicLink ?? false))
        }
        guard !isCancelled() else { throw CancellationError() }
        if let failure { throw failure }
        items.sort {
            if $0.isFolder != $1.isFolder { return $0.isFolder }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        return FolderPreviewSnapshot(items: items, truncated: truncated)
    }
}
