import Foundation

/// Stable identifiers for built-in shortcut icons, independent of AppKit/themes.
public enum PlaceIcon: String, CaseIterable, Sendable {
    case folder, home, documents, photos, camera, music, video, work
    case archive, code, downloads, desktop, drive, network, favorite, art
}

/// An ordered set of folder shortcuts. No metadata reads or bookmark resolution:
/// disconnected servers must not delay loading or editing the sidebar.
public final class PlacesStore {
    public static let preferencesKey = "sidebar.places.v1"
    public static let iconsPreferencesKey = "sidebar.placeIcons.v1"
    public private(set) var folders: [URL]
    private var icons: [String: PlaceIcon] = [:]
    private let preferences: UserDefaults?

    public init(preferences: UserDefaults? = .standard, home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.preferences = preferences
        if let saved = preferences?.array(forKey: Self.preferencesKey) {
            // An explicitly empty array means the user removed every Place.
            folders = Self.unique(saved.compactMap { value in
                guard let path = value as? String, path.hasPrefix("/"), !path.contains("\0") else { return nil }
                return URL(fileURLWithPath: path, isDirectory: true)
            })
        } else {
            folders = Self.unique([home] + ["Desktop", "Documents", "Downloads", "Pictures"].map {
                home.appendingPathComponent($0, isDirectory: true)
            } + [URL(fileURLWithPath: "/", isDirectory: true)])
        }
        let paths = Set(folders.map(\.path))
        for (path, value) in preferences?.dictionary(forKey: Self.iconsPreferencesKey) ?? [:] {
            if paths.contains(path), let raw = value as? String, let icon = PlaceIcon(rawValue: raw) {
                icons[path] = icon
            }
        }
    }

    public func contains(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        let path = url.standardizedFileURL.path
        return folders.contains { $0.path == path }
    }

    @discardableResult public func add(_ urls: [URL]) -> Bool {
        let updated = Self.unique(folders + urls)
        guard updated != folders else { return false }
        folders = updated; save(); return true
    }

    @discardableResult public func remove(_ url: URL) -> Bool {
        guard contains(url) else { return false }
        let path = url.standardizedFileURL.path
        folders.removeAll { $0.path == path }
        if icons.removeValue(forKey: path) != nil { saveIcons() }
        save(); return true
    }

    /// Nil uses the standard icon for this shortcut.
    public func icon(for url: URL) -> PlaceIcon? {
        guard url.isFileURL else { return nil }
        return icons[url.standardizedFileURL.path]
    }

    @discardableResult public func setIcon(_ icon: PlaceIcon?, for url: URL) -> Bool {
        guard contains(url) else { return false }
        let path = url.standardizedFileURL.path
        guard icons[path] != icon else { return false }
        icons[path] = icon; saveIcons(); return true
    }

    private func save() { preferences?.set(folders.map(\.path), forKey: Self.preferencesKey) }
    private func saveIcons() { preferences?.set(icons.mapValues(\.rawValue), forKey: Self.iconsPreferencesKey) }
    private static func unique(_ urls: [URL]) -> [URL] {
        var seen = Set<String>()
        return urls.compactMap { url in
            guard url.isFileURL else { return nil }
            let path = url.standardizedFileURL.path
            guard path.hasPrefix("/"), !path.contains("\0"), seen.insert(path).inserted else { return nil }
            return URL(fileURLWithPath: path, isDirectory: true)
        }
    }
}
