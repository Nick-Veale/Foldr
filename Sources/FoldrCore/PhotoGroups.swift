import Foundation

public enum FileViewMode: String, Sendable { case list, tiles, photos }

public struct PhotoGroup: Sendable {
    public let preview: FileEntry
    public let companions: [FileEntry]
    public var rawFiles: [FileEntry] { companions.filter { $0.url.pathExtension.lowercased() == "raf" } }
    public var badge: String {
        preview.url.pathExtension.uppercased() + (rawFiles.isEmpty ? "" : " + RAF")
    }
}

public struct BrowserListing: Sendable {
    public let entries: [FileEntry]
    public let photoGroups: [URL: PhotoGroup]
    public let representativeByURL: [URL: URL]
    public let hiddenRawCount: Int

    /// Pair from metadata already fetched for this directory. No image decoding,
    /// extra file reads, recursive scans, or merging across directory boundaries.
    public static func make(_ source: [FileEntry], mode: FileViewMode, sort: FileSort = .name,
                            ascending: Bool = true, filter: String = "") -> BrowserListing {
        guard mode == .photos else {
            return BrowserListing(entries: FileSystem.sorted(source, by: sort, ascending: ascending, filter: filter),
                                  photoGroups: [:], representativeByURL: [:], hiddenRawCount: 0)
        }
        let preference = ["hif": 0, "heif": 1, "heic": 2, "jpg": 3, "jpeg": 4]
        var buckets: [String: [FileEntry]] = [:]
        var visible = source.filter(\.isBrowsable)
        var rawCount = 0
        for entry in source where !entry.isDirectory {
            let ext = entry.url.pathExtension.lowercased()
            if ext == "raf" { rawCount += 1 }
            guard ext == "raf" || preference[ext] != nil else { continue }
            let stem = entry.url.deletingPathExtension().lastPathComponent.precomposedStringWithCanonicalMapping
            let key = entry.url.deletingLastPathComponent().standardizedFileURL.path + "\0" + stem
            buckets[key, default: []].append(entry)
        }
        var groups: [URL: PhotoGroup] = [:]
        var representatives: [URL: URL] = [:]
        for bucket in buckets.values {
            let candidates = bucket.filter { preference[$0.url.pathExtension.lowercased()] != nil }
            guard let preview = candidates.min(by: {
                let a = preference[$0.url.pathExtension.lowercased()]!, b = preference[$1.url.pathExtension.lowercased()]!
                return a == b ? $0.name < $1.name : a < b
            }) else { continue }
            let companions = bucket.filter { $0.url != preview.url }.sorted { $0.name < $1.name }
            groups[preview.url] = PhotoGroup(preview: preview, companions: companions)
            for member in bucket { representatives[member.url] = preview.url }
            visible.append(preview)
        }
        return BrowserListing(entries: FileSystem.sorted(visible, by: sort, ascending: ascending, filter: filter),
                              photoGroups: groups, representativeByURL: representatives, hiddenRawCount: rawCount)
    }
}
