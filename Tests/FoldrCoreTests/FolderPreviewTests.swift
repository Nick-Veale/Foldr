import Foundation
import Testing
import FoldrCore

struct FolderPreviewTests {
    private func fixture(_ work: (URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FoldrFolderPreview-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        try work(root)
    }
    @Test func listsImmediateChildrenWithFoldersFirstAndNaturalSorting() throws {
        try fixture { root in
            let folder = try FileSystem.createFolder(named: "Z Folder", in: root)
            try Data().write(to: folder.appendingPathComponent("nested.txt"))
            for name in ["file10.txt", "file2.txt", ".hidden"] { try Data().write(to: root.appendingPathComponent(name)) }
            let snapshot = try FolderPreviewSnapshot.read(root)
            #expect(snapshot.items.map(\.name) == ["Z Folder", "file2.txt", "file10.txt"])
            #expect(snapshot.items.first?.isFolder == true && !snapshot.truncated)
            #expect(try FolderPreviewSnapshot.read(root, showHidden: true).items.count == 4)
        }
    }
    @Test func capsTheSampleAndDistinguishesEmptyAndMissingFolders() throws {
        try fixture { root in
            #expect(try FolderPreviewSnapshot.read(root).items.isEmpty)
            for index in 0..<8 { try Data().write(to: root.appendingPathComponent("\(index).txt")) }
            let snapshot = try FolderPreviewSnapshot.read(root, limit: 3)
            #expect(snapshot.items.count == 3 && snapshot.truncated)
            #expect(try !FolderPreviewSnapshot.read(root, limit: 8).truncated)
            #expect(throws: (any Error).self) { try FolderPreviewSnapshot.read(root.appendingPathComponent("missing")) }
        }
    }
    @Test func doesNotDescendIntoPackagesOrChildLinks() throws {
        try fixture { root in
            let target = try FileSystem.createFolder(named: "Target", in: root)
            let package = try FileSystem.createFolder(named: "Example.app", in: root)
            try Data().write(to: package.appendingPathComponent("package-content"))
            try Data().write(to: target.appendingPathComponent("child-content"))
            try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("Alias"), withDestinationURL: target)
            try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("Loop"), withDestinationURL: root)
            let snapshot = try FolderPreviewSnapshot.read(root)
            #expect(snapshot.items.count == 4)
            #expect(snapshot.items.first?.name == "Target")
            #expect(snapshot.items.first(where: { $0.name == "Alias" })?.isSymbolicLink == true)
            #expect(snapshot.items.first(where: { $0.name == "Example.app" })?.isPackage == true)
            #expect(try FolderPreviewSnapshot.read(root.appendingPathComponent("Alias")).items.map(\.name) == ["child-content"])
        }
    }
    @Test func cancellationStopsBeforeReading() throws {
        #expect(throws: CancellationError.self) {
            try FolderPreviewSnapshot.read(URL(fileURLWithPath: "/nonexistent-\(UUID().uuidString)"), isCancelled: { true })
        }
    }
}
