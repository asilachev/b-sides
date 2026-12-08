import Foundation

/// Credentials in a file inside the app's container, for the Mac (#103).
///
/// The owner's decision (docs/decisions.md → 2026-12-08): "Don't use keychain - it's annoying …
/// use other way to save password". An unsigned or locally signed Mac build can only use the login
/// keychain (#61), which ties its items to the build's code signature and asks for the login
/// password after every rebuild. So the Mac keeps the token and the client identifier in
/// `Application Support/B-Sides/credentials.json`: inside the sandbox container, readable and
/// writable by the user only (0600), excluded from backups, never logged. The iPhone keeps
/// `KeychainCredentialsStore`, which never prompts there.
///
/// The file is versioned JSON, `{"schemaVersion": 1, "token": …, "clientIdentifier": …,
/// "legacyKeychainChecked": true}` (AGENTS.md → Saved data is a promise):
/// - a file that doesn't parse is moved aside as `credentials.unreadable.json` and reads as signed
///   out, never as a crash;
/// - a file a newer version wrote is left as it is, for that version, and every call throws
///   `CredentialsFileError.newerSchema`, as the library cache does (`LibraryFileFormat`).
///
/// Sign-out (`removeToken()`) rewrites the file without the token and deletes any copy moved
/// aside. The client identifier stays, as it always has (`CredentialsStore.clientIdentifier()`).
///
/// The first time there is no file, the store asks `legacy` once for what an earlier build kept
/// in the Keychain, saves it here and remembers in the file that it asked, so later launches never
/// look in the Keychain again.
public final class FileCredentialsStore: CredentialsStore, @unchecked Sendable {
    // @unchecked: every access to `cached` goes through `lock`.
    public let file: URL
    private let legacy: (any LegacyCredentialsSource)?
    private let lock = NSLock()
    private var cached: CredentialsFile?

    /// The version this build writes. Bump it only with a migration step in `read()`.
    static let schemaVersion = 1

    /// - Parameters:
    ///   - file: where the credentials live; `defaultFile()` in the app.
    ///   - legacy: where an earlier build kept them, read once when there is no file yet.
    public init(file: URL, legacy: (any LegacyCredentialsSource)? = nil) {
        self.file = file
        self.legacy = legacy
    }

    /// `Application Support/B-Sides/credentials.json`, or the isolated run's copy (#74).
    public static func defaultFile() throws -> URL {
        try defaultFile(isolatedRoot: StorageLocation.isolatedRoot)
    }

    static func defaultFile(isolatedRoot root: URL?) throws -> URL {
        try StorageLocation.folder(
            .applicationSupportDirectory, isolatedName: "Application Support", root: root)
            .appending(path: "B-Sides", directoryHint: .isDirectory)
            .appending(path: "credentials.json")
    }

    // MARK: CredentialsStore

    public func token() throws -> PlexToken? {
        try lock.withLock { try load().token.map(PlexToken.init) }
    }

    public func setToken(_ token: PlexToken) throws {
        try update { $0.token = token.value }
    }

    public func removeToken() throws {
        try update { $0.token = nil }
        // A copy moved aside may still hold a token: sign-out leaves none behind.
        try? FileManager.default.removeItem(at: unreadableFile)
    }

    public func storedClientIdentifier() throws -> String? {
        try lock.withLock { try load().clientIdentifier }
    }

    public func setClientIdentifier(_ identifier: String) throws {
        try update { $0.clientIdentifier = identifier }
    }

    // MARK: The file

    var unreadableFile: URL {
        file.deletingPathExtension().appendingPathExtension("unreadable").appendingPathExtension(
            "json")
    }

    private func update(_ change: (inout CredentialsFile) -> Void) throws {
        try lock.withLock {
            var contents = try load()
            change(&contents)
            try write(contents)
            cached = contents
        }
    }

    /// The file's contents, read once and then kept in memory. Call with `lock` held.
    private func load() throws -> CredentialsFile {
        if let cached { return cached }
        var contents: CredentialsFile
        var fromLegacy = LegacyCredentials()
        if let read = try read() {
            contents = read
        } else {
            // No file yet: the one look at an earlier build's Keychain items (#103).
            fromLegacy = legacy?.readWithoutPrompt() ?? LegacyCredentials()
            contents = CredentialsFile(legacyKeychainChecked: true)
            contents.token = fromLegacy.token?.value
            contents.clientIdentifier = fromLegacy.clientIdentifier
        }
        if !FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) {
            // Saved before anything leaves the Keychain, so a failed write loses nothing, and
            // saved even when empty, to remember that the Keychain was looked at. A folder that
            // can't be written isn't a reason to fail a read: the next save reports it.
            let saved = (try? write(contents)) != nil
            // Only what was read without a prompt is deleted; anything else stays there.
            if saved, fromLegacy.token != nil || fromLegacy.clientIdentifier != nil {
                legacy?.remove(
                    token: fromLegacy.token != nil,
                    clientIdentifier: fromLegacy.clientIdentifier != nil)
            }
        }
        cached = contents
        return contents
    }

    /// What the file holds, or `nil` when there is none or it was unreadable and moved aside.
    private func read() throws -> CredentialsFile? {
        guard let data = try? Data(contentsOf: file) else {
            return FileManager.default.fileExists(atPath: file.path(percentEncoded: false))
                ? moveAside() : nil
        }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let found = json["schemaVersion"] as? Int
        else { return moveAside() }
        if found > Self.schemaVersion {
            throw CredentialsFileError.newerSchema(found: found, supported: Self.schemaVersion)
        }
        // Version 1 is the first (#103): nothing older to migrate from yet.
        guard found == Self.schemaVersion,
            let contents = try? JSONDecoder().decode(CredentialsFile.self, from: data)
        else { return moveAside() }
        return contents
    }

    /// Moves an unreadable file aside, keeping it for whoever wants to look, and starts again
    /// signed out. The legacy Keychain was looked at before the file could exist, so it isn't
    /// looked at again.
    private func moveAside() -> CredentialsFile? {
        try? FileManager.default.removeItem(at: unreadableFile)
        try? FileManager.default.moveItem(at: file, to: unreadableFile)
        return CredentialsFile(legacyKeychainChecked: true)
    }

    /// Writes the file atomically, readable and writable by the user only from the first byte: a
    /// temporary file made with 0600 is renamed over the old one, so a crash leaves the old file,
    /// never half a new one, and the token is never in a file others can read.
    private func write(_ contents: CredentialsFile) throws {
        let folder = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        var stored = contents
        stored.schemaVersion = Self.schemaVersion
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(stored)
        let temporary = folder.appending(path: ".credentials-\(UUID().uuidString).tmp")
        guard
            FileManager.default.createFile(
                atPath: temporary.path(percentEncoded: false), contents: data,
                attributes: [.posixPermissions: 0o600])
        else { throw CocoaError(.fileWriteUnknown) }
        guard rename(temporary.path(percentEncoded: false), file.path(percentEncoded: false)) == 0
        else {
            try? FileManager.default.removeItem(at: temporary)
            throw CocoaError(.fileWriteUnknown)
        }
        // Signing in again on a new Mac is easy; a token in a backup is not (#103).
        var url = file
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
    }
}

/// `credentials.json`'s contents. The token is a plain `String` only here, between the file and
/// `PlexToken`; the type never prints it.
struct CredentialsFile: Codable, Equatable, Sendable, CustomStringConvertible {
    var schemaVersion = FileCredentialsStore.schemaVersion
    var token: String?
    var clientIdentifier: String?
    /// Whether the store has had its one look at the legacy Keychain (#103).
    var legacyKeychainChecked: Bool?

    var description: String {
        "CredentialsFile(token: \(token == nil ? "none" : "redacted"), legacyKeychainChecked: "
            + "\(legacyKeychainChecked ?? false))"
    }
}

/// What can stop the credentials file from opening.
public enum CredentialsFileError: Error, Equatable, Sendable {
    /// A newer version of the app wrote the file. It is left as it is, for that version.
    case newerSchema(found: Int, supported: Int)
}

/// Where an earlier build kept the credentials, read once to move them into the file (#103).
public protocol LegacyCredentialsSource: Sendable {
    /// What can be read without showing any prompt. Anything that would need one, or fails,
    /// comes back as `nil`.
    func readWithoutPrompt() -> LegacyCredentials
    /// Deletes the items that were read, after they were saved elsewhere.
    func remove(token: Bool, clientIdentifier: Bool)
}

/// What a `LegacyCredentialsSource` found.
public struct LegacyCredentials: Hashable, Sendable {
    public var token: PlexToken?
    public var clientIdentifier: String?

    public init(token: PlexToken? = nil, clientIdentifier: String? = nil) {
        self.token = token
        self.clientIdentifier = clientIdentifier
    }
}
