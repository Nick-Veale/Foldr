import Foundation
import Testing
@testable import FoldrCore

struct PlacesStoreTests {
    private let home = URL(fileURLWithPath: "/Users/demo", isDirectory: true)
    private func folder(_ path: String) -> URL { URL(fileURLWithPath: path, isDirectory: true) }

    @Test func editsSurviveRestartIncludingAnEmptyList() {
        let name = "FoldrPlacesTest-\(UUID().uuidString)"
        let preferences = UserDefaults(suiteName: name)!
        defer { preferences.removePersistentDomain(forName: name) }
        let store = PlacesStore(preferences: preferences, home: home)
        #expect(store.folders.map(\.path) == ["/Users/demo", "/Users/demo/Desktop", "/Users/demo/Documents", "/Users/demo/Downloads", "/Users/demo/Pictures", "/"])
        #expect(store.remove(home))
        let share = folder("/Volumes/Offline Server/Photo Archive")
        #expect(store.add([share]))
        let restored = PlacesStore(preferences: preferences, home: home)
        #expect(restored.folders == store.folders)
        #expect(!restored.contains(home) && restored.contains(share))
        for url in restored.folders { restored.remove(url) }
        #expect(PlacesStore(preferences: preferences, home: home).folders.isEmpty)
        #expect(restored.add([home]))
        #expect(PlacesStore(preferences: preferences, home: home).folders == [home])
    }

    @Test func normalizesDuplicatesWithoutResolvingOfflineFolders() {
        let store = PlacesStore(preferences: nil, home: home)
        let share = folder("/Volumes/Offline Server/Photos")
        let another = folder("/Volumes/Offline Server/子供 & Holidays")
        #expect(store.add([share, folder(share.path + "/../Photos/"), another, share]))
        #expect(Array(store.folders.suffix(2)) == [share, another])
        #expect(!store.add([folder(share.path + "/./"), URL(string: "https://example.com/folder")!]))
        #expect(store.remove(folder(share.path + "/./")))
        #expect(!store.contains(share) && store.contains(another))
    }

    @Test func ignoresMalformedSavedEntries() {
        let name = "FoldrPlacesTest-\(UUID().uuidString)"
        let preferences = UserDefaults(suiteName: name)!
        defer { preferences.removePersistentDomain(forName: name) }
        preferences.set(["relative", 42, "/Volumes/Archive", "/Volumes/Archive/./", "/bad\0path", "https://example.com"] as [Any], forKey: PlacesStore.preferencesKey)
        #expect(PlacesStore(preferences: preferences, home: home).folders.map(\.path) == ["/Volumes/Archive"])
        // A temporary/documentation store never reads the saved preferences.
        #expect(PlacesStore(preferences: nil, home: home).folders.first == home)
    }

    @Test func removingAShortcutNeverDeletesItsFolder() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FoldrPlaces-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("keep.txt")
        try Data("keep me".utf8).write(to: file)
        let store = PlacesStore(preferences: nil, home: home)
        store.add([root]); store.remove(root)
        #expect(try String(contentsOf: file, encoding: .utf8) == "keep me")
    }

    @Test func iconChoicesSurviveRestartAndCanBeReset() {
        let name = "FoldrPlacesIconsTest-\(UUID().uuidString)"
        let preferences = UserDefaults(suiteName: name)!
        defer { preferences.removePersistentDomain(forName: name) }
        let store = PlacesStore(preferences: preferences, home: home)
        let share = folder("/Volumes/Offline Server/Photos")
        store.add([share])
        let originalFolders = store.folders
        #expect(store.setIcon(.camera, for: folder(share.path + "/./")))
        #expect(store.setIcon(.favorite, for: home))
        #expect(!store.setIcon(.camera, for: share))
        let restored = PlacesStore(preferences: preferences, home: home)
        #expect(restored.folders == originalFolders)
        #expect(restored.icon(for: share) == .camera && restored.icon(for: home) == .favorite)
        #expect(restored.setIcon(nil, for: share))
        let reset = PlacesStore(preferences: preferences, home: home)
        #expect(reset.icon(for: share) == nil && reset.icon(for: home) == .favorite)
        reset.remove(home); reset.add([home])
        #expect(PlacesStore(preferences: preferences, home: home).icon(for: home) == nil)
        #expect(PlacesStore(preferences: nil, home: home).icon(for: home) == nil)
    }

    @Test func oldPlacesAndInvalidIconPreferencesKeepTheirDefaults() {
        let name = "FoldrPlacesIconsTest-\(UUID().uuidString)"
        let preferences = UserDefaults(suiteName: name)!
        defer { preferences.removePersistentDomain(forName: name) }
        // Existing installations retain their exact saved list without migration.
        preferences.set([home.path, "/Volumes/Offline"], forKey: PlacesStore.preferencesKey)
        let old = PlacesStore(preferences: preferences, home: home)
        #expect(old.folders.map(\.path) == [home.path, "/Volumes/Offline"])
        #expect(old.icon(for: home) == nil)
        preferences.set([home.path: "not-an-icon", "/Volumes/Offline": 7, "/missing": "camera"] as [String: Any], forKey: PlacesStore.iconsPreferencesKey)
        let store = PlacesStore(preferences: preferences, home: home)
        #expect(store.icon(for: home) == nil && store.icon(for: folder("/Volumes/Offline")) == nil)
        #expect(!store.setIcon(.camera, for: folder("/missing")))
        #expect(store.icon(for: folder("/missing")) == nil)
        #expect(!store.setIcon(.home, for: URL(string: "https://example.com")!))
    }
}
