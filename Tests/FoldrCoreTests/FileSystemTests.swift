import Foundation
import Testing
@testable import FoldrCore

@Suite final class FileSystemTests {
    var root: URL!
    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("FoldrTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    }
    deinit { if let root { try? FileManager.default.removeItem(at: root) } }
    @discardableResult func file(_ name: String, contents: String = "original", in directory: URL? = nil) throws -> URL {
        let url = (directory ?? root).appendingPathComponent(name); try Data(contents.utf8).write(to: url); return url
    }
    @Test func testListingHiddenFilesNaturalSortAndFoldersFirst() throws {
        try file("file10.txt"); try file("file2.txt"); try file(".secret")
        _ = try FileSystem.createFolder(named: "zebra", in: root)
        expectEqual(FileSystem.sorted(try FileSystem.list(root)).map(\.name), ["zebra", "file2.txt", "file10.txt"])
        expectEqual(try FileSystem.list(root, showHidden: true).count, 4)
        expectEqual(FileSystem.sorted(try FileSystem.list(root), filter: "FILE2").map(\.name), ["file2.txt"])
    }
    @Test func testCreateRenameAndCollisionPreserveContents() throws {
        let directory = try FileSystem.createFolder(named: "New folder", in: root)
        let renamed = try FileSystem.rename(directory, to: "Renamed")
        expectTrue(FileSystem.exists(renamed)); expectFalse(FileSystem.exists(directory))
        let one = try file("one.txt", contents: "first"), two = try file("two.txt", contents: "second")
        expectThrows(try FileSystem.rename(one, to: "two.txt"))
        expectEqual(try String(contentsOf: two, encoding: .utf8), "second")
        expectEqual(try String(contentsOf: one, encoding: .utf8), "first")
        expectThrows(try FileSystem.createFolder(named: "Renamed", in: root))
    }
    @Test func testInvalidNamesCannotEscapeDirectory() throws {
        for name in ["", " ", ".", "..", "../escaped", "slash/name", "colon:name", "line\nfeed", "nul\0name"] {
            expectThrows(try FileSystem.createFolder(named: name, in: root), name)
        }
        expectNoThrow(try FileSystem.createFolder(named: "日本語 & café", in: root))
    }
    @Test func testCopiesDoNotOverwriteAndKeepExtensions() throws {
        let original = try file("photo.png")
        let copy1 = try FileSystem.transfer(original, into: root)
        let copy2 = try FileSystem.transfer(original, into: root)
        expectEqual(copy1.lastPathComponent, "photo copy.png")
        expectEqual(copy2.lastPathComponent, "photo copy 2.png")
        expectEqual(try Data(contentsOf: original), try Data(contentsOf: copy1))
    }
    @Test func testRecursiveCopyAlsoRejectsSymlinkDestination() throws {
        let parent = try FileSystem.createFolder(named: "parent", in: root)
        let child = try FileSystem.createFolder(named: "child", in: parent)
        let link = root.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: child)
        expectThrows(try FileSystem.transfer(parent, into: parent))
        expectThrows(try FileSystem.transfer(parent, into: child))
        expectThrows(try FileSystem.transfer(parent, into: link))
        expectThrows(try FileSystem.transfer(parent, into: child, move: true))
    }
    @Test func testMovePreservesDataAndRefusesCollision() throws {
        let destination = try FileSystem.createFolder(named: "destination", in: root)
        let original = try file("one.txt")
        let moved = try FileSystem.transfer(original, into: destination, move: true)
        expectFalse(FileSystem.exists(original)); expectEqual(try String(contentsOf: moved, encoding: .utf8), "original")
        let other = try file("one.txt", contents: "other")
        expectThrows(try FileSystem.transfer(other, into: destination, move: true))
        expectEqual(try String(contentsOf: moved, encoding: .utf8), "original")
        expectTrue(FileSystem.exists(other))
        expectThrows(try FileSystem.transfer(moved, into: destination, move: true))
    }
    @Test func testTransferIntoLinkedFolderAndCaseOnlyRename() throws {
        let destination = try FileSystem.createFolder(named: "destination", in: root)
        let link = root.appendingPathComponent("shortcut")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: destination)
        let source = try file("note.txt")
        let result = try FileSystem.transfer(source, into: link)
        expectEqual(try String(contentsOf: result, encoding: .utf8), "original")
        let renamed = try FileSystem.rename(source, to: "NOTE.txt")
        expectEqual(renamed.lastPathComponent, "NOTE.txt")
        expectEqual(try String(contentsOf: renamed, encoding: .utf8), "original")
    }
    @Test func testDirectoryCopyAndDanglingLinkCollision() throws {
        let source = try FileSystem.createFolder(named: "Folder.ext", in: root)
        try file("child.txt", in: source)
        let copy = try FileSystem.transfer(source, into: root)
        expectEqual(copy.lastPathComponent, "Folder.ext copy")
        expectTrue(FileSystem.exists(copy.appendingPathComponent("child.txt")))
        let dangling = root.appendingPathComponent("broken")
        try FileManager.default.createSymbolicLink(at: dangling, withDestinationURL: root.appendingPathComponent("absent"))
        expectTrue(FileSystem.exists(dangling))
        expectThrows(try FileSystem.createFolder(named: "broken", in: root))
    }
    @Test func testReaderReportsMissingDirectories() async throws {
        let reader = DirectoryReader()
        do { _ = try await reader.list(root.appendingPathComponent("missing"), showHidden: false); recordFailure("Expected error") }
        catch { expectTrue(error is CocoaError) }
    }
    @Test func testLargeDirectoryListing() throws {
        for n in 0..<2000 { try file("file-\(n).txt") }
        let start = Date()
        let entries = FileSystem.sorted(try FileSystem.list(root))
        let elapsed = Date().timeIntervalSince(start)
        expectEqual(entries.count, 2000)
        expectEqual(entries[1].name, "file-1.txt")
        print("PERFORMANCE: listed and naturally sorted 2,000 files in \(Int(elapsed * 1000)) ms")
    }
}

private func expectEqual<T: Equatable>(_ a: @autoclosure () throws -> T, _ b: @autoclosure () throws -> T, sourceLocation: SourceLocation = #_sourceLocation) {
    do { let left = try a(), right = try b(); #expect(left == right, sourceLocation: sourceLocation) }
    catch { Issue.record(error, sourceLocation: sourceLocation) }
}
private func expectTrue(_ value: @autoclosure () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) { #expect(value(), sourceLocation: sourceLocation) }
private func expectFalse(_ value: @autoclosure () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) { #expect(!value(), sourceLocation: sourceLocation) }
private func expectNil<T>(_ value: @autoclosure () -> T?, sourceLocation: SourceLocation = #_sourceLocation) { #expect(value() == nil, sourceLocation: sourceLocation) }
private func expectThrows<T>(_ value: @autoclosure () throws -> T, _ message: String = "Expected an error", sourceLocation: SourceLocation = #_sourceLocation) {
    do { _ = try value(); Issue.record(Comment(rawValue: message), sourceLocation: sourceLocation) } catch {}
}
private func expectNoThrow<T>(_ value: @autoclosure () throws -> T, sourceLocation: SourceLocation = #_sourceLocation) {
    do { _ = try value() } catch { Issue.record(error, sourceLocation: sourceLocation) }
}
private func recordFailure(_ message: String, sourceLocation: SourceLocation = #_sourceLocation) { Issue.record(Comment(rawValue: message), sourceLocation: sourceLocation) }
