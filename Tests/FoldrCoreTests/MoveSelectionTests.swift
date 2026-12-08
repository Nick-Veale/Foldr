import Foundation
import Testing
@testable import FoldrCore

@Suite final class MoveSelectionTests {
    let root: URL
    let source: URL
    let destination: URL
    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("FoldrMove-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        source = try FileSystem.createFolder(named: "Source", in: root)
        destination = try FileSystem.createFolder(named: "Destination", in: root)
    }
    deinit { try? FileManager.default.removeItem(at: root) }
    func file(_ name: String, in directory: URL? = nil, contents: String = "original") throws -> URL {
        let url = (directory ?? source).appendingPathComponent(name)
        try Data(contents.utf8).write(to: url); return url
    }
    @Test func movesFilesFoldersAndLinksWithoutFollowingLinks() throws {
        let a = try file("a.txt"), folder = try FileSystem.createFolder(named: "Folder", in: source)
        _ = try file("inside.txt", in: folder)
        let target = try file("target.txt", in: destination)
        let link = source.appendingPathComponent("shortcut"), dangling = source.appendingPathComponent("broken")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        try FileManager.default.createSymbolicLink(at: dangling, withDestinationURL: root.appendingPathComponent("absent"))
        let moved = try FileSystem.moveSelection([a, folder, link, dangling, a], into: destination)
        #expect(moved.count == 4)
        #expect(try FileSystem.list(source, showHidden: true).isEmpty)
        #expect(try String(contentsOf: destination.appendingPathComponent("a.txt"), encoding: .utf8) == "original")
        #expect(FileSystem.exists(destination.appendingPathComponent("Folder/inside.txt")))
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: destination.appendingPathComponent("shortcut").path) == target.path)
        #expect(FileSystem.exists(destination.appendingPathComponent("broken")))
        #expect(FileSystem.exists(target))
    }
    @Test func preflightsEntireSelectionBeforeMoving() throws {
        let a = try file("a.txt"), b = try file("b.txt")
        let collision = try file("b.txt", in: destination, contents: "keep me")
        #expect(throws: (any Error).self) { try FileSystem.moveSelection([a, b], into: destination) }
        #expect(FileSystem.exists(a) && FileSystem.exists(b))
        #expect(!FileSystem.exists(destination.appendingPathComponent("a.txt")))
        #expect(try String(contentsOf: collision, encoding: .utf8) == "keep me")
        #expect(throws: (any Error).self) { try FileSystem.moveSelection([a, source.appendingPathComponent("missing")], into: destination) }
        #expect(FileSystem.exists(a))
        #expect(throws: (any Error).self) { try FileSystem.moveSelection([], into: destination) }
        #expect(throws: (any Error).self) { try FileSystem.moveSelection([a], into: b) }
    }
    @Test func refusesSameFolderDescendantsAndAliasDestinations() throws {
        let a = try file("a.txt"), child = try FileSystem.createFolder(named: "Child", in: source)
        let alias = root.appendingPathComponent("alias")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: source)
        #expect(throws: (any Error).self) { try FileSystem.moveSelection([a], into: source) }
        #expect(throws: (any Error).self) { try FileSystem.moveSelection([a], into: alias) }
        #expect(throws: (any Error).self) { try FileSystem.moveSelection([source], into: child) }
        #expect(throws: (any Error).self) { try FileSystem.moveSelection([source], into: alias) }
        #expect(FileSystem.exists(a))
    }
    @Test func duplicateTargetsAndDanglingLinksNeverOverwrite() throws {
        let a = try file("a.txt"), other = try file("a.txt", in: root)
        #expect(throws: (any Error).self) { try FileSystem.moveSelection([a, other], into: destination) }
        let dangling = destination.appendingPathComponent("a.txt")
        try FileManager.default.createSymbolicLink(at: dangling, withDestinationURL: root.appendingPathComponent("missing"))
        #expect(throws: (any Error).self) { try FileSystem.moveSelection([a], into: destination) }
        #expect(FileSystem.exists(a) && FileSystem.exists(other) && FileSystem.exists(dangling))
    }
    @Test func rollsBackCompletedMovesAfterFailure() throws {
        let a = try file("a.txt"), b = try file("b.txt")
        #expect(throws: (any Error).self) {
            try FileSystem.moveSelection([a, b], into: destination) { from, to in
                if from == b { throw CocoaError(.fileWriteNoPermission) }
                try FileManager.default.moveItem(at: from, to: to)
            }
        }
        #expect(FileSystem.exists(a) && FileSystem.exists(b))
        #expect(try FileSystem.list(destination).isEmpty)
    }
    @Test func rollbackDoesNotOverwriteNewFilesAndReportsRemainingLocation() throws {
        let a = try file("a.txt"), b = try file("b.txt")
        do {
            _ = try FileSystem.moveSelection([a, b], into: destination) { from, to in
                if from == b {
                    try Data("new content".utf8).write(to: a)
                    throw CocoaError(.fileWriteNoPermission)
                }
                try FileManager.default.moveItem(at: from, to: to)
            }
            Issue.record("Expected move failure")
        } catch {
            #expect(error.localizedDescription.contains(destination.appendingPathComponent("a.txt").path))
        }
        #expect(try String(contentsOf: a, encoding: .utf8) == "new content")
        #expect(try String(contentsOf: destination.appendingPathComponent("a.txt"), encoding: .utf8) == "original")
        #expect(FileSystem.exists(b))
    }
}
