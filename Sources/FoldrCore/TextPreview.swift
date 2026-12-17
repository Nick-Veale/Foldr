import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// Bounded, read-only text sampling. Call from a worker, never the UI thread.
public struct TextPreview: Sendable {
    public static let byteLimit = 256 * 1024
    public static let characterLimit = 64_000
    public let text: String
    public let truncated: Bool

    public static func read(_ url: URL, isCancelled: () -> Bool = { false }) throws -> TextPreview? {
        guard !isCancelled() else { return nil }
        // Opening a named pipe must not tie up a worker waiting for a writer.
        let fd = open(url.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw CocoaError(.fileReadUnknown) }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG) else { return nil }
        var data = Data()
        while data.count <= byteLimit, !isCancelled() {
            let chunk = try file.read(upToCount: min(32 * 1024, byteLimit + 1 - data.count)) ?? Data()
            if chunk.isEmpty { break }
            data.append(chunk)
        }
        guard !isCancelled() else { return nil }
        let clipped = data.count > byteLimit
        if clipped { data = data.prefix(byteLimit) }
        let text: String?
        if data.starts(with: [0xff, 0xfe]) || data.starts(with: [0xfe, 0xff]) {
            if data.count % 2 != 0 { data.removeLast() }
            var decoded = String(data: data, encoding: .utf16)
            if decoded == nil, clipped, data.count >= 2 {
                data.removeLast(2); decoded = String(data: data, encoding: .utf16)
            }
            text = decoded
        } else {
            // Do not display binary data as a wall of replacement/control glyphs.
            guard !data.contains(where: { $0 < 32 && ![9, 10, 12, 13].contains($0) }) else { return nil }
            var decoded = String(data: data, encoding: .utf8)
            if decoded == nil, clipped {
                // A bounded read can end in the middle of a UTF-8 character.
                for _ in 0..<3 where decoded == nil && !data.isEmpty {
                    data.removeLast(); decoded = String(data: data, encoding: .utf8)
                }
            }
            text = decoded ?? String(data: data, encoding: .windowsCP1252)
        }
        guard var text else { return nil }
        if text.first == "\u{feff}" { text.removeFirst() }
        guard !text.unicodeScalars.contains(where: { $0.value == 0 }) else { return nil }
        let prefix = String(text.prefix(characterLimit))
        return TextPreview(text: prefix, truncated: clipped || prefix.utf8.count < text.utf8.count)
    }
}
