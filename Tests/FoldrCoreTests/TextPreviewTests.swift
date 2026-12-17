import Foundation
import Testing
import FoldrCore
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

struct TextPreviewTests {
    private func fixture(_ work: (URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FoldrText-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        try work(root)
    }
    @Test func readsUnicodeUTF16AndEmptyFiles() throws {
        try fixture { root in
            let file = root.appendingPathComponent("sample.txt"), text = "Hello café 日本語\nSecond line\n"
            for encoding in [String.Encoding.utf8, .utf16] {
                try text.data(using: encoding)!.write(to: file)
                let preview = try #require(try TextPreview.read(file))
                #expect(preview.text == text && !preview.truncated)
            }
            try Data().write(to: file)
            #expect(try TextPreview.read(file)?.text == "")
        }
    }
    @Test func boundsLargeFilesAndHandlesCutUTF8Characters() throws {
        try fixture { root in
            let file = root.appendingPathComponent("large.log")
            try Data(repeating: 65, count: 2 * TextPreview.byteLimit).write(to: file)
            let preview = try #require(try TextPreview.read(file))
            #expect(preview.truncated && preview.text.count == TextPreview.characterLimit)
            let text = String(repeating: "😀", count: TextPreview.byteLimit / 4 + 10)
            try Data(("a" + text).utf8).write(to: file)
            let unicode = try #require(try TextPreview.read(file))
            #expect(unicode.truncated && !unicode.text.contains("�") && unicode.text.hasPrefix("a😀"))
            try ("a" + text).data(using: .utf16)!.write(to: file)
            let utf16 = try #require(try TextPreview.read(file))
            #expect(utf16.truncated && !utf16.text.contains("�") && utf16.text.hasPrefix("a😀"))
        }
    }
    @Test func rejectsBinaryDirectoriesAndPipesWithoutBlocking() throws {
        try fixture { root in
            let file = root.appendingPathComponent("binary.txt")
            try Data([0, 1, 2, 3, 255]).write(to: file)
            #expect(try TextPreview.read(file) == nil)
            #expect(try TextPreview.read(root) == nil)
            let fifo = root.appendingPathComponent("pipe.txt")
            #expect(mkfifo(fifo.path, 0o600) == 0)
            #expect(try TextPreview.read(fifo) == nil)
        }
    }
    @Test func cancellationAvoidsOpeningMissingFiles() throws {
        let missing = URL(fileURLWithPath: "/nonexistent-foldr-\(UUID().uuidString)")
        #expect(try TextPreview.read(missing, isCancelled: { true }) == nil)
        #expect(throws: (any Error).self) { try TextPreview.read(missing) }
    }
}
