import Foundation
import Testing

@testable import BSidesKit

/// #103: the Mac keeps the token and the client identifier in a file, never prompting for the
/// Keychain, and moves an earlier build's Keychain items over once, without a prompt.
@Suite("File credentials")
struct FileCredentialsStoreTests {
    /// A fresh folder per test, removed at the end.
    final class Folder {
        let url = FileManager.default.temporaryDirectory
            .appending(path: "credentials-\(UUID().uuidString)", directoryHint: .isDirectory)
        var file: URL { url.appending(path: "B-Sides/credentials.json") }
        deinit { try? FileManager.default.removeItem(at: url) }
    }

    @Test("The file keeps the token and the client identifier across launches")
    func roundTrip() throws {
        let folder = Folder()
        let store = FileCredentialsStore(file: folder.file)
        #expect(try store.token() == nil)
        try store.setToken(PlexToken(Demo.token))
        let identifier = try store.clientIdentifier()

        let relaunched = FileCredentialsStore(file: folder.file)
        #expect(try relaunched.token() == PlexToken(Demo.token))
        #expect(try relaunched.clientIdentifier() == identifier)
        try relaunched.setToken(PlexToken("demo-token-2"))
        #expect(
            try FileCredentialsStore(file: folder.file).token() == PlexToken("demo-token-2"),
            "A second sign-in replaces the token")
    }

    @Test("Sign-out removes the token from the file and keeps the client identifier")
    func signOutRemovesToken() async throws {
        let folder = Folder()
        let store = FileCredentialsStore(file: folder.file)
        let account = PlexAccount(store: store, transport: FakePlexTV([.offline]))
        try await account.signIn(with: PlexToken(Demo.token))
        let identifier = try store.clientIdentifier()

        try await account.signOut()

        let relaunched = FileCredentialsStore(file: folder.file)
        #expect(try relaunched.token() == nil)
        #expect(try relaunched.clientIdentifier() == identifier)
        let text = try String(contentsOf: folder.file, encoding: .utf8)
        #expect(!text.contains(Demo.token), "No token is left on disk")
    }

    @Test("The file is readable and writable by the user only, and left out of backups")
    func permissions() throws {
        let folder = Folder()
        let store = FileCredentialsStore(file: folder.file)
        try store.setToken(PlexToken(Demo.token))
        try store.setToken(PlexToken("demo-token-2"))

        let attributes = try FileManager.default.attributesOfItem(
            atPath: folder.file.path(percentEncoded: false))
        #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        let values = try folder.file.resourceValues(forKeys: [.isExcludedFromBackupKey])
        #expect(values.isExcludedFromBackup == true)
        let leftovers = try FileManager.default.contentsOfDirectory(
            atPath: folder.file.deletingLastPathComponent().path(percentEncoded: false))
        #expect(leftovers == ["credentials.json"], "The atomic write leaves no temporary file")
    }

    @Test("The file is versioned JSON")
    func versionedJSON() throws {
        let folder = Folder()
        try FileCredentialsStore(file: folder.file).setClientIdentifier("demo-client-0001")
        let json = try #require(
            JSONSerialization.jsonObject(with: Data(contentsOf: folder.file)) as? [String: Any])
        #expect(json["schemaVersion"] as? Int == 1)
        #expect(json["clientIdentifier"] as? String == "demo-client-0001")
    }

    @Test("A corrupt file reads as signed out and is moved aside, not deleted")
    func corruptFile() throws {
        let folder = Folder()
        try FileManager.default.createDirectory(
            at: folder.file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{not json".utf8).write(to: folder.file)
        let legacy = FakeLegacyCredentials(LegacyCredentials(token: PlexToken(Demo.token)))
        let store = FileCredentialsStore(file: folder.file, legacy: legacy)

        #expect(try store.token() == nil)
        #expect(legacy.reads == 0, "A file existed, so the Keychain isn't looked at")
        let aside = folder.url.appending(path: "B-Sides/credentials.unreadable.json")
        #expect(try String(contentsOf: aside, encoding: .utf8) == "{not json")

        try store.setToken(PlexToken("demo-token-2"))
        #expect(try FileCredentialsStore(file: folder.file).token() == PlexToken("demo-token-2"))
        try store.removeToken()
        #expect(!FileManager.default.fileExists(atPath: aside.path(percentEncoded: false)),
            "Sign-out removes the copy moved aside too")
    }

    @Test("A file from a newer version is left as it is and reported, not overwritten")
    func newerSchema() throws {
        let folder = Folder()
        try FileManager.default.createDirectory(
            at: folder.file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let newer = Data(#"{"schemaVersion": 99, "token": "demo-token"}"#.utf8)
        try newer.write(to: folder.file)
        let store = FileCredentialsStore(file: folder.file)

        #expect(throws: CredentialsFileError.newerSchema(found: 99, supported: 1)) {
            try store.token()
        }
        #expect(throws: CredentialsFileError.newerSchema(found: 99, supported: 1)) {
            try store.setToken(PlexToken(Demo.token))
        }
        #expect(try Data(contentsOf: folder.file) == newer)
        #expect(
            ConnectProblem(CredentialsFileError.newerSchema(found: 99, supported: 1)).message
                .contains("newer version"))
    }

    @Test("An isolated run keeps its own credentials file, apart from the owner's")
    func isolatedFile() throws {
        let folder = Folder()
        let isolated = try FileCredentialsStore.defaultFile(isolatedRoot: folder.url)
        let owner = try FileCredentialsStore.defaultFile(isolatedRoot: nil)
        #expect(isolated.path().hasPrefix(folder.url.path()))
        #expect(isolated.lastPathComponent == "credentials.json")
        #expect(owner != isolated)
        #expect(
            owner.path(percentEncoded: false).hasSuffix(
                "Application Support/B-Sides/credentials.json"))
    }

    @Test("The Keychain items an earlier build left are moved into the file once, then deleted")
    func migratesFromLegacy() throws {
        let folder = Folder()
        let legacy = FakeLegacyCredentials(
            LegacyCredentials(token: PlexToken(Demo.token), clientIdentifier: "demo-client-0001"))
        let store = FileCredentialsStore(file: folder.file, legacy: legacy)

        #expect(try store.token() == PlexToken(Demo.token))
        #expect(try store.clientIdentifier() == "demo-client-0001")
        #expect(legacy.removed == [.init(token: true, clientIdentifier: true)])

        let relaunched = FileCredentialsStore(file: folder.file, legacy: legacy)
        #expect(try relaunched.token() == PlexToken(Demo.token))
        #expect(legacy.reads == 1, "Later launches never look in the Keychain again")
    }

    @Test("A Keychain item that would need a prompt is left alone, and the user signs in again")
    func legacyNeedingPrompt() throws {
        let folder = Folder()
        // What `LegacyKeychainCredentials` returns for an item it can't read without a prompt.
        let legacy = FakeLegacyCredentials(LegacyCredentials())
        let store = FileCredentialsStore(file: folder.file, legacy: legacy)

        #expect(try store.token() == nil)
        #expect(legacy.removed.isEmpty, "Nothing is deleted from the Keychain")
        #expect(legacy.reads == 1)
        _ = try FileCredentialsStore(file: folder.file, legacy: legacy).token()
        #expect(legacy.reads == 1, "The file remembers that the Keychain was looked at")
    }

    @Test("A folder that can't be written reads as signed out, and nothing leaves the Keychain")
    func unwritableFolder() throws {
        let folder = Folder()
        try FileManager.default.createDirectory(
            at: folder.url, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o500])
        defer {
            try? FileManager.default.setAttributes(
                [.posixPermissions: 0o700], ofItemAtPath: folder.url.path(percentEncoded: false))
        }
        let legacy = FakeLegacyCredentials(LegacyCredentials(token: PlexToken(Demo.token)))
        let store = FileCredentialsStore(file: folder.file, legacy: legacy)

        #expect(try store.token() == PlexToken(Demo.token), "Still signed in for this launch")
        #expect(legacy.removed.isEmpty, "Not saved, so the Keychain item stays")
        #expect(throws: (any Error).self) { try store.setToken(PlexToken("demo-token-2")) }
    }

    @Test("Only the items that were read come over, and only they are deleted")
    func partialLegacy() throws {
        let folder = Folder()
        let legacy = FakeLegacyCredentials(LegacyCredentials(clientIdentifier: "demo-client-0001"))
        let store = FileCredentialsStore(file: folder.file, legacy: legacy)

        #expect(try store.token() == nil)
        #expect(try store.clientIdentifier() == "demo-client-0001")
        #expect(legacy.removed == [.init(token: false, clientIdentifier: true)])
    }

    @Test("The file's description never shows the token")
    func redacted() {
        let contents = CredentialsFile(token: Demo.token, clientIdentifier: "demo-client-0001")
        #expect(!String(describing: contents).contains(Demo.token))
        #expect(!String(reflecting: contents).contains(Demo.token))
    }
}

/// A legacy source in memory, so tests never touch the real Keychain.
final class FakeLegacyCredentials: LegacyCredentialsSource, @unchecked Sendable {
    // @unchecked: every access goes through `lock`.
    struct Removal: Equatable {
        var token: Bool
        var clientIdentifier: Bool
    }

    private let lock = NSLock()
    private let found: LegacyCredentials
    private var readCount = 0
    private var removals: [Removal] = []

    init(_ found: LegacyCredentials) { self.found = found }

    var reads: Int { lock.withLock { readCount } }
    var removed: [Removal] { lock.withLock { removals } }

    func readWithoutPrompt() -> LegacyCredentials {
        lock.withLock { readCount += 1 }
        return found
    }

    func remove(token: Bool, clientIdentifier: Bool) {
        lock.withLock { removals.append(Removal(token: token, clientIdentifier: clientIdentifier)) }
    }
}
