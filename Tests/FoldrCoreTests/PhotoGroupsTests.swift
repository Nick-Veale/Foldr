import Foundation
import Testing
@testable import FoldrCore

@Suite final class PhotoGroupsTests {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("FoldrPhotoTests-\(UUID().uuidString)")
    init() throws { try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false) }
    deinit { try? FileManager.default.removeItem(at: root) }
    func file(_ name: String, in directory: URL? = nil) throws -> FileEntry {
        let url = (directory ?? root).appendingPathComponent(name)
        try Data(name.utf8).write(to: url)
        return try FileEntry(url: url)
    }
    @Test func pairsPreferRenderedPhotoAndKeepFolders() throws {
        let entries = try [file("DSCF0001.HIF"), file("DSCF0001.RAF"), file("DSCF0001.JPG"),
                           file("DSCF0002.jpeg"), file("DSCF0002.rAf"), file("orphan.RAF"),
                           file("solo.jpg"), file("notes.txt"), file("edited.version.hif"), file("edited.version.raf")]
        let folder = try FileEntry(url: FileSystem.createFolder(named: "Album", in: root))
        let result = BrowserListing.make(entries + [folder], mode: .photos)
        #expect(result.entries.map(\.name) == ["Album", "DSCF0001.HIF", "DSCF0002.jpeg", "edited.version.hif", "solo.jpg"])
        #expect(result.hiddenRawCount == 4)
        #expect(result.photoGroups[entries[0].url]?.companions.map(\.name) == ["DSCF0001.JPG", "DSCF0001.RAF"])
        #expect(result.photoGroups[entries[0].url]?.badge == "HIF + RAF")
        #expect(result.photoGroups[entries[3].url]?.badge == "JPEG + RAF")
        #expect(result.representativeByURL[entries[1].url] == entries[0].url)
        #expect(result.representativeByURL[entries[5].url] == nil)
        #expect(BrowserListing.make(entries, mode: .list).entries.count == entries.count)
        #expect(BrowserListing.make(entries, mode: .tiles).entries.count == entries.count)
    }
    @Test func filteringKeepsCompanionsAndSortingUsesPreview() throws {
        let entries = try [file("photo10.hif"), file("photo10.RAF"), file("photo2.JPG"), file("photo2.raf")]
        let filtered = BrowserListing.make(entries, mode: .photos, filter: ".hif")
        #expect(filtered.entries.map(\.name) == ["photo10.hif"])
        #expect(filtered.photoGroups[entries[0].url]?.rawFiles.map(\.name) == ["photo10.RAF"])
        #expect(BrowserListing.make(entries, mode: .photos).entries.map(\.name) == ["photo2.JPG", "photo10.hif"])
        #expect(BrowserListing.make(entries, mode: .photos, ascending: false).entries.map(\.name) == ["photo10.hif", "photo2.JPG"])
    }
    @Test func boundariesAndFilenameCaseAreRespected() throws {
        let other = try FileSystem.createFolder(named: "Other", in: root)
        let entries = try [file("photo.JPG"), file("PHOTO.RAF"), file("photo.RAF", in: other), file("photo.HIF", in: other)]
        let result = BrowserListing.make(entries, mode: .photos)
        #expect(result.entries.count == 2)
        #expect(result.photoGroups[entries[0].url]?.rawFiles.isEmpty == true)
        #expect(result.photoGroups[entries[3].url]?.rawFiles.map(\.url) == [entries[2].url])
    }
    @Test func groupsLargeFolderFromCachedMetadata() throws {
        var entries: [FileEntry] = []
        for n in 0..<1000 { entries += try [file("DSCF\(n).HIF"), file("DSCF\(n).RAF")] }
        let start = Date()
        let result = BrowserListing.make(entries, mode: .photos)
        #expect(result.entries.count == 1000 && result.hiddenRawCount == 1000)
        print("PERFORMANCE: grouped and sorted 2,000 photo files in \(Int(Date().timeIntervalSince(start) * 1000)) ms")
    }
}
