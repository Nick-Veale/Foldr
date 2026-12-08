import Foundation
import Testing
@testable import FoldrCore

struct GroupingAndPreviewTests {
    private func fixture(_ work: (URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FoldrGroup-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        try work(root)
    }
    @Test func groupsFilesDirectoriesAndSymlinksWithoutFollowingThem() throws {
        try fixture { root in
            let a = root.appendingPathComponent("a.txt")
            try Data("keep me".utf8).write(to: a)
            let b = try FileSystem.createFolder(named: "B", in: root)
            let link = root.appendingPathComponent("shortcut")
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: b)
            let folder = try FileSystem.groupSelection([a, b, link, a], named: "日本語 & café", in: root)
            #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 3)
            #expect(try String(contentsOf: folder.appendingPathComponent("a.txt"), encoding: .utf8) == "keep me")
            #expect(!FileSystem.exists(a) && !FileSystem.exists(b))
            #expect(try FileManager.default.destinationOfSymbolicLink(atPath: folder.appendingPathComponent("shortcut").path) == b.path)
        }
    }
    @Test func validatesAllSourcesBeforeMovingAndRefusesCollisions() throws {
        try fixture { root in
            let a = root.appendingPathComponent("a.txt"); try Data([7]).write(to: a)
            let existing = try FileSystem.createFolder(named: "Existing", in: root)
            #expect(throws: (any Error).self) { try FileSystem.groupSelection([a], named: "Existing", in: root) }
            #expect(throws: (any Error).self) { try FileSystem.groupSelection([], named: "Empty", in: root) }
            #expect(throws: (any Error).self) { try FileSystem.groupSelection([a], named: "../escape", in: root) }
            #expect(throws: (any Error).self) { try FileSystem.groupSelection([a, root.appendingPathComponent("missing")], named: "Invalid", in: root) }
            #expect(throws: (any Error).self) { try FileSystem.groupSelection([a], named: "Wrong parent", in: existing) }
            #expect(FileSystem.exists(a))
            #expect(!FileSystem.exists(root.appendingPathComponent("Invalid")))
        }
    }
    @Test func rollsBackAfterPartialMoveFailure() throws {
        try fixture { root in
            let a = root.appendingPathComponent("a"), b = root.appendingPathComponent("b")
            try Data([1]).write(to: a); try Data([2]).write(to: b)
            #expect(throws: GroupSelectionError.self) {
                try FileSystem.groupSelection([a, b], named: "Group", in: root) { source, target in
                    if source == b { throw CocoaError(.fileWriteNoPermission) }
                    try FileManager.default.moveItem(at: source, to: target)
                }
            }
            #expect(try Data(contentsOf: a) == Data([1]))
            #expect(try Data(contentsOf: b) == Data([2]))
            #expect(!FileSystem.exists(root.appendingPathComponent("Group")))
        }
    }
    @Test func reportsRecoveryPathAndNeverOverwritesDuringRollback() throws {
        try fixture { root in
            let a = root.appendingPathComponent("a"), b = root.appendingPathComponent("b")
            try Data([1]).write(to: a); try Data([2]).write(to: b)
            do {
                _ = try FileSystem.groupSelection([a, b], named: "Group", in: root) { source, target in
                    if source == b { try Data([9]).write(to: a); throw CocoaError(.fileWriteNoPermission) }
                    try FileManager.default.moveItem(at: source, to: target)
                }
                Issue.record("Expected a partial failure")
            } catch {
                #expect(error.localizedDescription.contains(root.appendingPathComponent("Group/a").path))
            }
            #expect(try Data(contentsOf: a) == Data([9]))
            #expect(try Data(contentsOf: root.appendingPathComponent("Group/a")) == Data([1]))
            #expect(try Data(contentsOf: b) == Data([2]))
        }
    }
    @Test func extractsBoundedRAFPreviewAndRejectsBadOffsets() throws {
        try fixture { root in
            let file = root.appendingPathComponent("camera.RAF")
            let jpeg = Data([0xff, 0xd8, 1, 2, 0xff, 0xd9])
            var header = Data(repeating: 0, count: 128)
            header.replaceSubrange(0..<16, with: "FUJIFILMCCD-RAW ".utf8)
            func put(_ value: UInt32, at offset: Int) {
                for i in 0..<4 { header[offset+i] = UInt8(truncatingIfNeeded: value >> (8 * (3-i))) }
            }
            put(128, at: 84); put(UInt32(jpeg.count), at: 88)
            try (header + jpeg).write(to: file)
            #expect(try RAFPreview.embeddedJPEG(at: file) == jpeg)
            put(UInt32.max, at: 84); try (header + jpeg).write(to: file)
            #expect(try RAFPreview.embeddedJPEG(at: file) == nil)
            put(128, at: 84); put(UInt32.max, at: 88); try (header + jpeg).write(to: file)
            #expect(try RAFPreview.embeddedJPEG(at: file) == nil)
            try Data([0xff]).write(to: file)
            #expect(try RAFPreview.embeddedJPEG(at: file) == nil)
        }
    }
    @Test func recognizesCameraFileExtensionsCaseInsensitively() throws {
        try fixture { root in
            for name in ["photo.HIF", "photo.RAF", "photo.HEIF", "photo.jpg"] { try Data().write(to: root.appendingPathComponent(name)) }
            #expect(try FileSystem.list(root).allSatisfy(\.isImage))
        }
    }
}
