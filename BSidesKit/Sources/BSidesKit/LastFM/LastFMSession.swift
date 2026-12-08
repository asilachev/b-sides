import Foundation

/// The app's Last.fm API account (#129): the key and secret from the gitignored
/// `App/Secrets.xcconfig`, which `scripts/secrets` writes from `.env`, into the Info.plist. A
/// build without them has no Last.fm at all: Settings doesn't offer it.
public struct LastFMConfig: Hashable, Sendable {
    public var apiKey: String
    public var secret: String

    public init(apiKey: String, secret: String) {
        self.apiKey = apiKey
        self.secret = secret
    }

    public static let apiKeyInfoKey = "LastFMAPIKey"
    public static let secretInfoKey = "LastFMAPISecret"

    /// The bundle's key and secret, or `nil` when either is missing or empty.
    public static func fromBundle(_ bundle: Bundle = .main) -> LastFMConfig? {
        from(info: bundle.infoDictionary ?? [:])
    }

    static func from(info: [String: Any]) -> LastFMConfig? {
        guard let key = info[apiKeyInfoKey] as? String, let secret = info[secretInfoKey] as? String,
            Self.isFilled(key), Self.isFilled(secret)
        else { return nil }
        return LastFMConfig(apiKey: key, secret: secret)
    }

    /// Not empty, and not a build setting left unexpanded.
    private static func isFilled(_ value: String) -> Bool {
        !value.trimmingCharacters(in: .whitespaces).isEmpty && !value.hasPrefix("$(")
    }
}

/// A Last.fm session key. Like `PlexToken`, it prints as redacted, so it never reaches a log.
public struct LastFMSessionKey: Hashable, Sendable, Codable, CustomStringConvertible,
    CustomDebugStringConvertible, CustomReflectable
{
    public let value: String

    public init(_ value: String) {
        self.value = value
    }

    public var description: String { "LastFMSessionKey(redacted)" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: []) }

    public init(from decoder: any Decoder) throws {
        value = try decoder.singleValueContainer().decode(String.self)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(value)
    }
}

/// The connected Last.fm account: its name, to show in Settings, and the session key that signs
/// every request. Last.fm's sessions don't expire; the user revokes them on Last.fm.
public struct LastFMSession: Hashable, Sendable, Codable {
    public var username: String
    public var key: LastFMSessionKey

    public init(username: String, key: LastFMSessionKey) {
        self.username = username
        self.key = key
    }
}

/// Where the Last.fm session lives: beside the Plex sign-in, the same way (#103): a file only
/// the user can read on the Mac, the Keychain on the iPhone.
public protocol LastFMSessionStore: Sendable {
    func load() throws -> LastFMSession?
    func save(_ session: LastFMSession) throws
    func remove() throws
}

/// The session in the Keychain, under the app's service (`StorageLocation.keychainService`, so
/// an isolated run has its own).
public struct KeychainLastFMSessionStore: LastFMSessionStore {
    static let account = "lastfm-session"
    private let keychain: KeychainCredentialsStore

    public init(service: String = StorageLocation.keychainService) {
        keychain = KeychainCredentialsStore(service: service)
    }

    public func load() throws -> LastFMSession? {
        guard let json = try keychain.readValue(account: Self.account) else { return nil }
        return try? JSONDecoder().decode(LastFMSession.self, from: Data(json.utf8))
    }

    public func save(_ session: LastFMSession) throws {
        let data = try JSONEncoder().encode(session)
        try keychain.writeValue(String(decoding: data, as: UTF8.self), account: Self.account)
    }

    public func remove() throws {
        try keychain.deleteValue(account: Self.account)
    }
}

/// The session in `Application Support/B-Sides/lastfm.json` on the Mac, as the Plex sign-in is
/// kept (docs/decisions.md → The Mac keeps the sign-in in a file): versioned JSON, 0600, written
/// atomically and left out of backups.
public struct FileLastFMSessionStore: LastFMSessionStore {
    static let schemaVersion = 1
    public let file: URL

    public init(file: URL) {
        self.file = file
    }

    /// `Application Support/B-Sides/lastfm.json`, or the isolated run's copy (#74).
    public static func standard() throws -> FileLastFMSessionStore {
        FileLastFMSessionStore(
            file: try StorageLocation.applicationSupport()
                .appending(path: "B-Sides", directoryHint: .isDirectory)
                .appending(path: "lastfm.json"))
    }

    struct Contents: Codable {
        var schemaVersion: Int
        var session: LastFMSession?
    }

    public func load() throws -> LastFMSession? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        let contents = try JSONDecoder().decode(Contents.self, from: data)
        guard contents.schemaVersion <= Self.schemaVersion else { return nil }
        return contents.session
    }

    public func save(_ session: LastFMSession) throws {
        try write(Contents(schemaVersion: Self.schemaVersion, session: session))
    }

    public func remove() throws {
        guard FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) else { return }
        try FileManager.default.removeItem(at: file)
    }

    /// A temporary file made 0600 renamed over the old one, so the key is never in a file others
    /// can read and a crash never leaves half a file.
    private func write(_ contents: Contents) throws {
        let folder = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(contents)
        let temporary = folder.appending(path: ".lastfm-\(UUID().uuidString).tmp")
        guard
            FileManager.default.createFile(
                atPath: temporary.path(percentEncoded: false), contents: data,
                attributes: [.posixPermissions: 0o600])
        else { throw CocoaError(.fileWriteUnknown) }
        guard rename(temporary.path(percentEncoded: false), file.path(percentEncoded: false)) == 0 else {
            try? FileManager.default.removeItem(at: temporary)
            throw CocoaError(.fileWriteUnknown)
        }
        var url = file
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
    }
}

/// A session in memory, for tests and previews.
public final class InMemoryLastFMSessionStore: LastFMSessionStore, @unchecked Sendable {
    // @unchecked: `session` is only touched under `lock`.
    private let lock = NSLock()
    private var session: LastFMSession?

    public init(_ session: LastFMSession? = nil) {
        self.session = session
    }

    public func load() throws -> LastFMSession? { lock.withLock { session } }
    public func save(_ session: LastFMSession) throws { lock.withLock { self.session = session } }
    public func remove() throws { lock.withLock { session = nil } }
}
