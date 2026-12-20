import Foundation

public struct FileEntry: Identifiable, Sendable, Equatable {
    public var id: URL { url }
    public let url: URL
    public let name: String
    public let isDirectory: Bool
    public let isPackage: Bool
    public let isSymbolicLink: Bool
    public let size: Int64
    public let modified: Date?
    public let fileIdentifier: String
    public let attributesModified: Date?
    /// Includes identity so a replacement with the same size/mtime cannot reuse
    /// the previous file's preview. These values are prefetched with listings.
    public var previewVersion: String {
        "\(fileIdentifier)|\(attributesModified?.timeIntervalSince1970 ?? 0)|\(size)|\(modified?.timeIntervalSince1970 ?? 0)"
    }
    public var isBrowsable: Bool { isDirectory && !isPackage }
    public var isImage: Bool { !isDirectory && Self.imageExtensions.contains(url.pathExtension.lowercased()) }
    public static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "heic", "heif", "hif", "webp", "tiff", "tif", "bmp", "avif", "raf", "dng", "cr2", "cr3", "nef", "arw", "orf", "rw2"]
    public var kind: String {
        if isSymbolicLink { return "Alias / Link" }
        if isPackage { return url.pathExtension.lowercased() == "app" ? "Application" : "Package" }
        if isDirectory { return "Folder" }
        let ext = url.pathExtension.lowercased()
        if isImage { return ["raf", "dng", "cr2", "cr3", "nef", "arw", "orf", "rw2"].contains(ext) ? "RAW image" : "Image" }
        switch ext {
        case "png", "jpg", "jpeg", "gif", "heic", "webp", "tiff", "bmp": return "Image"
        case "pdf": return "PDF document"
        case "txt", "md", "rtf": return "Text document"
        case "zip", "gz", "tar", "dmg": return "Archive"
        case "mp4", "mov", "m4v": return "Movie"
        case "mp3", "m4a", "wav", "aiff": return "Audio"
        default: return ext.isEmpty ? "Document" : "\(ext.uppercased()) file"
        }
    }

    public init(url: URL, refresh: Bool = true) throws {
        var metadataURL = url
        if refresh { metadataURL.removeAllCachedResourceValues() }
        let values = try metadataURL.resourceValues(forKeys: FileSystem.resourceKeys)
        self.url = url.standardizedFileURL
        name = url.lastPathComponent
        isSymbolicLink = values.isSymbolicLink ?? false
        let target = isSymbolicLink ? try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.isDirectoryKey, .isPackageKey]) : nil
        isDirectory = target?.isDirectory ?? values.isDirectory ?? false
        isPackage = target?.isPackage ?? values.isPackage ?? false
        size = Int64(values.fileSize ?? 0)
        modified = values.contentModificationDate
        fileIdentifier = (values.fileResourceIdentifier as? Data)?.base64EncodedString()
            ?? (values.fileResourceIdentifier as? NSNumber)?.stringValue ?? ""
        attributesModified = values.attributeModificationDate
    }
}

public enum FileSort: String, Sendable { case name, kind, size, modified }

public enum FileOperationError: LocalizedError {
    case invalidName, alreadyExists(String), recursiveCopy, sameLocation, notDirectory
    public var errorDescription: String? {
        switch self {
        case .invalidName: return "Choose a name that isn't empty, '.' or '..', and doesn't contain a slash, colon, or control character."
        case .alreadyExists(let name): return "“\(name)” already exists here. Nothing was replaced."
        case .recursiveCopy: return "A folder can't be copied or moved inside itself."
        case .sameLocation: return "This item is already in that folder."
        case .notDirectory: return "That path isn't a folder."
        }
    }
}

public enum FileSystem {
    public static let resourceKeys: Set<URLResourceKey> = [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey, .fileResourceIdentifierKey, .attributeModificationDateKey]

    public static func list(_ directory: URL, showHidden: Bool = false) throws -> [FileEntry] {
        let options: FileManager.DirectoryEnumerationOptions = showHidden ? [] : [.skipsHiddenFiles]
        return try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(resourceKeys), options: options).compactMap { try? FileEntry(url: $0, refresh: false) }
    }

    public static func sorted(_ entries: [FileEntry], by sort: FileSort = .name, ascending: Bool = true, filter: String = "") -> [FileEntry] {
        let filtered = filter.isEmpty ? entries : entries.filter { $0.name.localizedStandardContains(filter) }
        return filtered.sorted { a, b in
            if a.isBrowsable != b.isBrowsable { return a.isBrowsable }
            let comparison: ComparisonResult
            switch sort {
            case .name: comparison = a.name.localizedStandardCompare(b.name)
            case .kind: comparison = a.kind.localizedStandardCompare(b.kind)
            case .size: comparison = a.size == b.size ? .orderedSame : (a.size < b.size ? .orderedAscending : .orderedDescending)
            case .modified: comparison = (a.modified ?? .distantPast).compare(b.modified ?? .distantPast)
            }
            if comparison == .orderedSame { return a.name.localizedStandardCompare(b.name) == .orderedAscending }
            return ascending ? comparison == .orderedAscending : comparison == .orderedDescending
        }
    }

    public static func validateName(_ name: String) throws {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              name != ".", name != "..", !name.contains("/"), !name.contains(":"),
              name.rangeOfCharacter(from: .controlCharacters) == nil else { throw FileOperationError.invalidName }
    }

    public static func exists(_ url: URL) -> Bool {
        // Also detects dangling symbolic links, which must never be overwritten.
        (try? FileManager.default.attributesOfItem(atPath: url.path)) != nil
    }

    public static func createFolder(named name: String, in directory: URL) throws -> URL {
        try validateName(name)
        let target = directory.appendingPathComponent(name, isDirectory: true)
        guard !exists(target) else { throw FileOperationError.alreadyExists(name) }
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
        return target
    }

    public static func rename(_ source: URL, to name: String) throws -> URL {
        try validateName(name)
        let target = source.deletingLastPathComponent().appendingPathComponent(name)
        if source.path == target.path { return source }
        if exists(target) {
            // On case-insensitive volumes, a case-only rename references the same inode.
            let sourceID = try source.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier
            let targetID = try target.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier
            let sameItem = (sourceID as? NSObject)?.isEqual(targetID) ?? false
            guard source.lastPathComponent.lowercased() == name.lowercased(), sameItem else { throw FileOperationError.alreadyExists(name) }
        }
        try FileManager.default.moveItem(at: source, to: target)
        return target
    }

    public static func transfer(_ source: URL, into directory: URL, move: Bool = false, willTransfer: (URL) -> Void = { _ in }) throws -> URL {
        let fm = FileManager.default
        let resolvedSource = source.resolvingSymlinksInPath().standardizedFileURL
        let resolvedDirectory = directory.resolvingSymlinksInPath().standardizedFileURL
        guard try resolvedDirectory.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else { throw FileOperationError.notDirectory }
        let entry = try FileEntry(url: source)
        if entry.isDirectory && !entry.isSymbolicLink {
            let prefix = resolvedSource.path == "/" ? "/" : resolvedSource.path + "/"
            guard resolvedDirectory != resolvedSource, !resolvedDirectory.path.hasPrefix(prefix) else { throw FileOperationError.recursiveCopy }
        }
        // Move the link itself, not the file it points to.
        if move && source.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL.path == resolvedDirectory.path { throw FileOperationError.sameLocation }
        var target = directory.appendingPathComponent(source.lastPathComponent)
        // Finder-style duplicate names: copies never replace existing items.
        if !move && exists(target) { target = availableCopyURL(for: source, in: directory) }
        guard !exists(target) else { throw FileOperationError.alreadyExists(target.lastPathComponent) }
        willTransfer(target)
        if move { try fm.moveItem(at: source, to: target) }
        else { try fm.copyItem(at: source, to: target) }
        return target
    }

    public static func availableCopyURL(for source: URL, in directory: URL) -> URL {
        let entry = try? FileEntry(url: source)
        let ext = entry?.isDirectory == true ? "" : source.pathExtension
        let stem = ext.isEmpty ? source.lastPathComponent : source.deletingPathExtension().lastPathComponent
        var n = 1
        while true {
            let suffix = n == 1 ? " copy" : " copy \(n)"
            let name = stem + suffix + (ext.isEmpty ? "" : "." + ext)
            let candidate = directory.appendingPathComponent(name)
            if !exists(candidate) { return candidate }
            n += 1
        }
    }
}

/// Directory reads never execute on the main actor.
public actor DirectoryReader {
    public init() {}
    public func list(_ directory: URL, showHidden: Bool) async throws -> [FileEntry] {
        // Suspending the actor lets a local navigation overtake a slow network read.
        try await Task.detached(priority: .userInitiated) {
            try FileSystem.list(directory, showHidden: showHidden)
        }.value
    }
    public func listing(_ directory: URL, showHidden: Bool, sort: FileSort, ascending: Bool, filter: String) async throws -> [FileEntry] {
        try await Task.detached(priority: .userInitiated) {
            FileSystem.sorted(try FileSystem.list(directory, showHidden: showHidden), by: sort, ascending: ascending, filter: filter)
        }.value
    }
}

