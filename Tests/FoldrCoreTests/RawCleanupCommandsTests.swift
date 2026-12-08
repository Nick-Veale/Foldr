import Foundation
import Testing
@testable import FoldrCore

@Suite final class RawCleanupCommandsTests {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("FoldrCleanupTests-\(UUID().uuidString)")
    init() throws { try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false) }
    deinit { try? FileManager.default.removeItem(at: root) }
    func file(_ name: String, in directory: URL) throws -> URL {
        let url = directory.appendingPathComponent(name); try Data(name.utf8).write(to: url); return url
    }
    // Only executes generated commands inside this suite's disposable fixtures.
    func run(_ script: String, shell: String = "/bin/sh") throws -> (Int32, String) {
        let task = Process(), output = Pipe()
        task.executableURL = URL(fileURLWithPath: shell); task.arguments = ["-c", script]
        task.currentDirectoryURL = root; task.standardOutput = output; task.standardError = FileHandle.nullDevice
        try task.run(); let data = output.fileHandleForReading.readDataToEndOfFile(); task.waitUntilExit()
        return (task.terminationStatus, String(decoding: data, as: UTF8.self))
    }
    @Test func recursiveCaseInsensitiveDeletionPreservesPhotosAndExternalLinks() throws {
        let target = try FileSystem.createFolder(named: "photo's $(touch INJECTED) `touch INJECTED2`", in: root)
        let child = try FileSystem.createFolder(named: ".hidden", in: target)
        let deeper = try FileSystem.createFolder(named: "Sub folder", in: child)
        let outside = try FileSystem.createFolder(named: "Outside", in: root)
        let raws = try [file("first.RAF", in: target), file("second.raf", in: child), file("-third.rAf", in: deeper)]
        let kept = try [file("first.HIF", in: target), file("second.JPG", in: child), file("third.raf.backup", in: deeper), file("outside.RAF", in: outside), file("cwd.RAF", in: root)]
        let folder = try FileSystem.createFolder(named: "directory.raf", in: target)
        let link = target.appendingPathComponent("linked folder")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
        let fileLink = target.appendingPathComponent("linked.RAF")
        try FileManager.default.createSymbolicLink(at: fileLink, withDestinationURL: kept[3])
        let commands = RawCleanupCommands(directory: target)
        let (previewStatus, preview) = try run(commands.preview)
        #expect(previewStatus == 0)
        for raw in raws { #expect(preview.contains(raw.lastPathComponent)); #expect(FileSystem.exists(raw)) }
        #expect(!preview.contains("outside.RAF") && !preview.contains("linked.RAF"))
        let (status, _) = try run(commands.removal, shell: "/bin/zsh")
        #expect(status == 0)
        for raw in raws { #expect(!FileSystem.exists(raw)) }
        for url in kept { #expect(try String(contentsOf: url, encoding: .utf8) == url.lastPathComponent) }
        for url in [folder, link, fileLink] { #expect(FileSystem.exists(url)) }
        #expect(!FileSystem.exists(root.appendingPathComponent("INJECTED")))
        #expect(!FileSystem.exists(root.appendingPathComponent("INJECTED2")))
    }
    @Test func missingDirectoryNeverDeletesFromCurrentDirectory() throws {
        let kept = try file("keep.RAF", in: root)
        let commands = RawCleanupCommands(directory: root.appendingPathComponent("absent"))
        let (status, _) = try run(commands.removal)
        #expect(status != 0 && FileSystem.exists(kept))
    }
    @Test func explicitlyChosenLinkedRootIsSupported() throws {
        let target = try FileSystem.createFolder(named: "Target", in: root)
        let raw = try file("photo.RAF", in: target)
        let link = root.appendingPathComponent("Chosen alias")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        let (status, _) = try run(RawCleanupCommands(directory: link).removal)
        #expect(status == 0 && !FileSystem.exists(raw) && FileSystem.exists(link))
    }
}
