import Foundation

public enum ServerAddressError: LocalizedError {
    case invalid, unsupported, embeddedPassword
    public var errorDescription: String? {
        switch self {
        case .invalid: return "Enter a server address such as smb://nas.local/share or \\server\\share."
        case .unsupported: return "Use an SMB, AFP, or NFS server address."
        case .embeddedPassword: return "Leave the password out of the address. macOS will ask for credentials securely if needed."
        }
    }
}

public enum ServerAddress {
    public static func parse(_ input: String) throws -> URL {
        var value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.rangeOfCharacter(from: .controlCharacters) == nil else { throw ServerAddressError.invalid }
        if value.hasPrefix("\\\\") { value = "smb://" + value.dropFirst(2).replacingOccurrences(of: "\\", with: "/") }
        else if !value.contains("://") { value = "smb://" + value }
        guard var parts = URLComponents(string: value), let host = parts.host, !host.isEmpty,
              host.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
              parts.query == nil, parts.fragment == nil else { throw ServerAddressError.invalid }
        let scheme = parts.scheme?.lowercased() ?? ""
        guard ["smb", "afp", "nfs"].contains(scheme) else { throw ServerAddressError.unsupported }
        guard parts.password == nil else { throw ServerAddressError.embeddedPassword }
        if let port = parts.port, !(1...65535).contains(port) { throw ServerAddressError.invalid }
        parts.scheme = scheme
        guard let url = parts.url else { throw ServerAddressError.invalid }
        return url
    }
    public static func isServerInput(_ input: String) -> Bool {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.hasPrefix("\\\\") || (value.contains("://") && !value.lowercased().hasPrefix("file://"))
    }
    public static func withoutCredentials(_ url: URL) -> URL {
        var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        parts.user = nil; parts.password = nil
        return parts.url ?? url
    }
}
