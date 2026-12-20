import Foundation
import Testing
@testable import FoldrCore

@Suite final class TransferProgressTests {
    let root: URL
    let source: URL
    let destination: URL
    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("FoldrTransfer-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        source = try FileSystem.createFolder(named: "Source", in: root)
        destination = try FileSystem.createFolder(named: "Destination", in: root)
    }
    deinit { try? FileManager.default.removeItem(at: root) }
    func file(_ name: String, in directory: URL? = nil) throws -> URL {
        let url = (directory ?? source).appendingPathComponent(name)
        try Data("complete contents of \(name)".utf8).write(to: url); return url
    }

    @Test func reportsCompletedCopiesBeforeStartingTheNextItem() throws {
        let a = try file("a.jpg"), b = try file("b.jpg")
        _ = try file("a.jpg", in: destination)
        var events: [FileTransferUpdate] = []
        let result = FileSystem.transferSelection([b, a, a], into: destination, progress: { update in
            events.append(update)
            if let pending = update.pendingDestination {
                #expect(!FileSystem.exists(pending))
                if update.currentItem == b { #expect(update.completed == 1) }
            }
            for change in update.changes {
                guard case .put(let entry) = change else { Issue.record("Copies must not remove sources"); continue }
                #expect(entry.size > 0)
                #expect((try? Data(contentsOf: entry.url).count) == Int(entry.size))
            }
        })
        #expect(result.errors.isEmpty)
        #expect(result.urls.map(\.lastPathComponent) == ["a copy.jpg", "b.jpg"])
        #expect(events.first?.phase == .preparing)
        #expect(events.last?.completed == 2 && events.last?.total == 2)
        #expect(FileSystem.exists(a) && FileSystem.exists(b))
    }

    @Test func failuresAreCountedWithoutDiscardingSuccessfulCopies() throws {
        let a = try file("a.jpg"), b = try file("b.jpg")
        var events: [FileTransferUpdate] = []
        let result = FileSystem.transferSelection([a, b], into: destination, move: false, progress: { events.append($0) }) { from, folder, move, starting in
            if from == b { throw CocoaError(.fileWriteNoPermission) }
            return try FileSystem.transfer(from, into: folder, move: move, willTransfer: starting)
        }
        #expect(result.urls.count == 1 && result.errors.count == 1)
        #expect(events.last?.completed == 1 && events.last?.failed == 1 && events.last?.total == 2)
        #expect(events.last?.pendingDestination == nil)
        #expect(FileSystem.exists(destination.appendingPathComponent("a.jpg")))
        #expect(!events.flatMap(\.changes).contains { $0.url.lastPathComponent == "b.jpg" })
    }

    @Test func completedMovesAndRollbackProduceMatchingListings() throws {
        let a = try file("a.jpg"), b = try file("b.jpg")
        let before = try FileSystem.list(source)
        var events: [FileTransferUpdate] = []
        #expect(throws: (any Error).self) {
            try FileSystem.moveSelection([a, b], into: destination, progress: { events.append($0) }) { from, to in
                if from == b { throw CocoaError(.fileWriteNoPermission) }
                try FileManager.default.moveItem(at: from, to: to)
            }
        }
        #expect(events.contains { $0.phase == .transferring && $0.completed == 1 && !$0.changes.isEmpty })
        #expect(events.contains { $0.phase == .rollingBack && !$0.changes.isEmpty })
        let changes = events.flatMap(\.changes)
        #expect(Set(FileTransferChange.applying(changes, to: before, in: source, showHidden: true).map(\.url)) == Set([a, b]))
        #expect(FileTransferChange.applying(changes, to: [], in: destination, showHidden: true).isEmpty)
        #expect(try FileSystem.list(destination).isEmpty)
    }

    @Test func preflightFailurePublishesNoCompletedFiles() throws {
        let a = try file("a.jpg"), b = try file("b.jpg")
        _ = try file("b.jpg", in: destination)
        var events: [FileTransferUpdate] = []
        #expect(throws: (any Error).self) {
            try FileSystem.moveSelection([a, b], into: destination, progress: { events.append($0) })
        }
        #expect(events.count == 1 && events.first?.phase == .preparing)
        #expect(events.flatMap(\.changes).isEmpty)
        #expect(FileSystem.exists(a) && FileSystem.exists(b))
    }

    @Test func changesStayInTheirDirectoryAndRespectHiddenFiles() throws {
        let hidden = try FileEntry(url: file(".hidden")), visible = try FileEntry(url: file("image.jpg"))
        let other = try FileEntry(url: file("other.jpg", in: destination))
        let changes: [FileTransferChange] = [.put(hidden), .put(visible), .put(other)]
        #expect(FileTransferChange.applying(changes, to: [], in: source, showHidden: false).map(\.url) == [visible.url])
        #expect(FileTransferChange.applying(changes, to: [], in: source, showHidden: true).count == 2)
        #expect(FileTransferChange.applying([.remove(visible.url)], to: [visible], in: source, showHidden: true).isEmpty)
    }
}
