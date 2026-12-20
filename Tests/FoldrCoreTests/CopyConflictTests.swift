import Foundation
import Testing
@testable import FoldrCore

@Suite final class CopyConflictTests {
    let root: URL
    let source: URL
    let destination: URL
    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("FoldrCopyConflicts-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        source = try FileSystem.createFolder(named: "Source", in: root)
        destination = try FileSystem.createFolder(named: "Destination", in: root)
    }
    deinit { try? FileManager.default.removeItem(at: root) }
    func file(_ name: String, in directory: URL, text: String) throws -> URL {
        let url = directory.appendingPathComponent(name)
        try Data(text.utf8).write(to: url); return url
    }
    func text(_ url: URL) throws -> String { try String(contentsOf: url, encoding: .utf8) }
    func pair(_ name: String = "photo.jpg") throws -> (URL, URL) {
        (try file(name, in: source, text: "incoming"), try file(name, in: destination, text: "original"))
    }
    func replace(_ from: URL, operations: CopyFileOperations = .init()) throws -> URL? {
        try FileSystem.copyResolvingConflicts(from, into: destination, resolve: { _ in .replace }, willTransfer: { _ in }, operations: operations)
    }

    @Test func replacementPreservesOriginalUntilIncomingCopyCompletes() throws {
        let (from, to) = try pair()
        var prompts = 0, sawStaging = false
        let result = FileSystem.transferSelection([from], into: destination, resolveConflict: { conflict in
            prompts += 1
            #expect(conflict.source.url == from && conflict.destination == to)
            #expect(!conflict.isSameItem)
            return CopyConflictDecision(.replace)
        }, progress: { update in
            if let stage = update.pendingDestination {
                sawStaging = true
                #expect(stage != to && stage.lastPathComponent.hasPrefix(".foldr-copy-"))
                #expect((try? self.text(to)) == "original")
            }
        })
        #expect(prompts == 1 && sawStaging && result.errors.isEmpty && !result.cancelled)
        #expect(result.urls == [to] && result.skipped == 0)
        #expect(try text(from) == "incoming")
        #expect(try text(to) == "incoming")
        #expect(try FileSystem.list(destination, showHidden: true).map(\.name) == ["photo.jpg"])
    }

    @Test func replaceAndSkipAllApplyOnlyToTheCurrentBatch() throws {
        let pairs = try ["a", "b", "c"].map { try pair($0) }
        var prompts = 0
        let replaced = FileSystem.transferSelection(pairs.map { $0.0 }, into: destination, resolveConflict: { _ in
            prompts += 1; return CopyConflictDecision(.replace, applyToAll: true)
        })
        #expect(prompts == 1 && replaced.urls.count == 3 && replaced.errors.isEmpty)
        for (_, target) in pairs { #expect(try text(target) == "incoming") }
        let skipped = FileSystem.transferSelection(pairs.map { $0.0 }, into: destination, resolveConflict: { _ in
            prompts += 1; return CopyConflictDecision(.skip, applyToAll: true)
        })
        #expect(prompts == 2 && skipped.urls.isEmpty && skipped.skipped == 3 && !skipped.cancelled)
    }

    @Test func individualSkipContinuesAndCancelKeepsCompletedCopies() throws {
        let first = try file("a-new", in: source, text: "new")
        let (conflict, target) = try pair("b-conflict")
        let last = try file("c-new", in: source, text: "last")
        var updates: [FileTransferUpdate] = []
        let cancelled = FileSystem.transferSelection([last, conflict, first], into: destination,
                                                     resolveConflict: { _ in CopyConflictDecision(.cancel, applyToAll: true) },
                                                     progress: { updates.append($0) })
        #expect(cancelled.cancelled && cancelled.urls.map(\.lastPathComponent) == ["a-new"] && cancelled.errors.isEmpty)
        #expect(updates.last?.phase == .cancelled && updates.last?.completed == 1)
        #expect(!FileSystem.exists(destination.appendingPathComponent("c-new")))
        #expect(try text(target) == "original")
        let skipped = FileSystem.transferSelection([conflict, last], into: destination, resolveConflict: { _ in CopyConflictDecision(.skip) })
        #expect(!skipped.cancelled && skipped.skipped == 1 && skipped.urls.map(\.lastPathComponent) == ["c-new"])
        #expect(try text(target) == "original")
    }

    @Test func replacingFoldersDoesNotMergeOldContents() throws {
        let from = try FileSystem.createFolder(named: "Album", in: source)
        let to = try FileSystem.createFolder(named: "Album", in: destination)
        _ = try file("new.jpg", in: from, text: "new")
        _ = try file("old.jpg", in: to, text: "old")
        #expect(try replace(from) == to)
        #expect(try FileSystem.list(to).map(\.name) == ["new.jpg"])
        #expect(try FileSystem.list(from).map(\.name) == ["new.jpg"])
        #expect(try FileSystem.list(destination, showHidden: true).count == 1)
    }

    @Test func fileAndFolderTypeChangesAreSupported() throws {
        let from = try FileSystem.createFolder(named: "item", in: source)
        _ = try file("inside", in: from, text: "new")
        let to = try file("item", in: destination, text: "old")
        _ = try replace(from)
        #expect(try FileEntry(url: to).isDirectory)
        try FileManager.default.removeItem(at: from)
        _ = try file("item", in: source, text: "file instead")
        _ = try replace(from)
        #expect(try !FileEntry(url: to).isDirectory)
        #expect(try text(to) == "file instead")
    }

    @Test func equalSizeAndDateReplacementRefreshesMetadataAndPreviewIdentity() throws {
        let (from, to) = try pair()
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        for url in [from, to] { try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path) }
        let before = try FileEntry(url: to)
        var published: FileEntry?
        let result = FileSystem.transferSelection([from], into: destination, resolveConflict: { _ in CopyConflictDecision(.replace) }, progress: { update in
            for case .put(let entry) in update.changes { published = entry }
        })
        let after = try FileEntry(url: to)
        #expect(result.errors.isEmpty && published == after)
        #expect(before.size == after.size && before.modified == after.modified)
        #expect(before.previewVersion != after.previewVersion && before != after)
        #expect(try FileSystem.list(destination).first == after)
    }

    @Test func replacingSymlinksDoesNotChangeTheirExternalTargets() throws {
        let external = try file("external", in: root, text: "keep external")
        let from = try file("link", in: source, text: "incoming")
        let to = destination.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: to, withDestinationURL: external)
        _ = try replace(from)
        #expect(try text(external) == "keep external")
        #expect(try text(to) == "incoming")
        #expect(try !FileEntry(url: to).isSymbolicLink)
        try FileManager.default.removeItem(at: from)
        try FileManager.default.createSymbolicLink(at: from, withDestinationURL: root.appendingPathComponent("missing"))
        _ = try replace(from)
        #expect(try FileEntry(url: to).isSymbolicLink)
        #expect(try FileEntry(url: from).isSymbolicLink)
    }

    @Test func failedIncomingCopyNeverTouchesExistingFile() throws {
        let (from, to) = try pair()
        var operations = CopyFileOperations()
        operations.copy = { _, staged in
            try Data("partial".utf8).write(to: staged)
            throw CocoaError(.fileWriteOutOfSpace)
        }
        #expect(throws: (any Error).self) { try replace(from, operations: operations) }
        #expect(try text(to) == "original")
        #expect(try text(from) == "incoming")
        #expect(try FileSystem.list(destination, showHidden: true).count == 1)
    }

    @Test func failedCommitRestoresExistingFile() throws {
        let (from, to) = try pair()
        var operations = CopyFileOperations()
        operations.move = { source, target in
            if source.lastPathComponent == "incoming" { throw CocoaError(.fileWriteNoPermission) }
            try FileManager.default.moveItem(at: source, to: target)
        }
        #expect(throws: (any Error).self) { try replace(from, operations: operations) }
        #expect(try text(to) == "original")
        #expect(try FileSystem.list(destination, showHidden: true).count == 1)
    }

    @Test func failedRestorePreservesBackupAndConcurrentDestination() throws {
        let (from, to) = try pair()
        var operations = CopyFileOperations()
        operations.move = { source, target in
            if source.lastPathComponent == "incoming" {
                try Data("concurrent file".utf8).write(to: target)
                throw CocoaError(.fileWriteNoPermission)
            }
            try FileManager.default.moveItem(at: source, to: target)
        }
        do { _ = try replace(from, operations: operations); Issue.record("Expected a commit failure") }
        catch CopyConflictFailure.recoveryRequired(let backup, _) { #expect(try text(backup) == "original") }
        #expect(try text(to) == "concurrent file")
        #expect(try text(from) == "incoming")
    }

    @Test func destinationChangedDuringDecisionIsNotOverwritten() throws {
        let (from, to) = try pair()
        let result = FileSystem.transferSelection([from], into: destination, resolveConflict: { _ in
            try? Data("edited while asking".utf8).write(to: to)
            return CopyConflictDecision(.replace)
        })
        #expect(result.urls.isEmpty && result.errors.count == 1)
        #expect(try text(to) == "edited while asking")
        #expect(try FileSystem.list(destination, showHidden: true).count == 1)
    }

    @Test func sameItemAndAliasesAreNeverRemoved() throws {
        let from = try file("same", in: source, text: "keep")
        let alias = root.appendingPathComponent("source-alias")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: source)
        var prompts = 0
        let result = FileSystem.transferSelection([from], into: alias, resolveConflict: { conflict in
            prompts += 1; #expect(conflict.isSameItem)
            return CopyConflictDecision(.replace)
        })
        #expect(prompts == 1 && result.errors.isEmpty && result.urls.count == 1)
        #expect(try text(from) == "keep")
        #expect(try FileSystem.list(source).count == 1)
    }

    @Test func sourceInsideExistingFolderCannotBeDeletedByReplacement() throws {
        let parent = try FileSystem.createFolder(named: "Album", in: destination)
        let nested = try FileSystem.createFolder(named: "Nested", in: parent)
        let from = try FileSystem.createFolder(named: "Album", in: nested)
        _ = try file("photo", in: from, text: "keep source")
        #expect(throws: (any Error).self) { try replace(from) }
        #expect(FileSystem.exists(from.appendingPathComponent("photo")))
    }

    @Test func aTargetCreatedDuringCopyStillGetsAConflictDecision() throws {
        let from = try file("race", in: source, text: "incoming")
        let to = destination.appendingPathComponent("race")
        var operations = CopyFileOperations(), prompts = 0
        operations.copy = { _, target in
            try Data("raced".utf8).write(to: target)
            throw CocoaError(.fileWriteFileExists)
        }
        let result = try FileSystem.copyResolvingConflicts(from, into: destination, resolve: { _ in prompts += 1; return .skip }, willTransfer: { _ in }, operations: operations)
        #expect(result == nil && prompts == 1)
        #expect(try text(to) == "raced")
    }

    @Test func cleanupFailureReportsWhereTemporaryDataRemains() throws {
        let (from, to) = try pair()
        var operations = CopyFileOperations()
        operations.remove = { _ in throw CocoaError(.fileWriteNoPermission) }
        do { _ = try replace(from, operations: operations); Issue.record("Expected cleanup failure") }
        catch CopyConflictFailure.cleanupRequired(let stage, _) { #expect(try text(stage.appendingPathComponent("previous")) == "original") }
        #expect(try text(to) == "incoming")
    }
}
