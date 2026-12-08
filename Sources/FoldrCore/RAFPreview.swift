import Foundation

public enum RAFPreview {
    /// The RAF header stores a big-endian JPEG offset/length at 0x54/0x58.
    /// Read just that bounded preview, not the (potentially huge) raw sensor data.
    public static func embeddedJPEG(at url: URL) throws -> Data? {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let size = try handle.seekToEnd(); try handle.seek(toOffset: 0)
        guard let header = try handle.read(upToCount: 92), header.count == 92,
              String(data: header.prefix(16), encoding: .ascii) == "FUJIFILMCCD-RAW " else { return nil }
        func uint32(_ at: Int) -> UInt64 { header[at..<(at+4)].reduce(0) { ($0 << 8) | UInt64($1) } }
        let offset = uint32(84), length = uint32(88)
        guard offset >= 92, length >= 2, length <= 64 * 1024 * 1024, offset <= size, length <= size - offset else { return nil }
        try handle.seek(toOffset: offset)
        guard let data = try handle.read(upToCount: Int(length)), data.count == Int(length), data[0] == 0xff, data[1] == 0xd8 else { return nil }
        return data
    }
}
