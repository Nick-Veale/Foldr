import Foundation
import Testing
@testable import FoldrCore

@Suite struct ServerAddressTests {
    @Test func normalizesWindowsPathsAndBareHosts() throws {
        #expect(try ServerAddress.parse(#"\\nas.local\shared files"#).absoluteString == "smb://nas.local/shared%20files")
        #expect(try ServerAddress.parse("  192.168.1.20/photos  ").absoluteString == "smb://192.168.1.20/photos")
        #expect(try ServerAddress.parse("SMB://nas.local/share").scheme == "smb")
        #expect(try ServerAddress.parse("smb://[fe80::1]:445/share").port == 445)
    }
    @Test func rejectsBadAddressesAndEmbeddedPasswords() {
        for address in ["", "smb://", "smb:///share", "file:///tmp", "ftp://nas/share", "smb://host:70000/share", "smb://host/share?x=1", "smb://host/share#anchor", "smb://user:secret@host/share", "smb://host\n/share"] {
            #expect(throws: (any Error).self) { try ServerAddress.parse(address) }
        }
    }
    @Test func distinguishesServerAndLocalPathsAndRedactsSavedIdentity() throws {
        #expect(ServerAddress.isServerInput(#"\\nas\share"#))
        #expect(ServerAddress.isServerInput("smb://nas/share"))
        #expect(!ServerAddress.isServerInput("file:///Volumes/share"))
        #expect(!ServerAddress.isServerInput("/Volumes/share"))
        let url = try ServerAddress.parse("smb://nick@nas.local/share")
        #expect(ServerAddress.withoutCredentials(url).absoluteString == "smb://nas.local/share")
    }
}
