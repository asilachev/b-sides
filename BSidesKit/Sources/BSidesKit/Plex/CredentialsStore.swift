import Foundation
import Security

/// Where the plex.tv token and the per-install client identifier live.
///
/// The iPhone uses `KeychainCredentialsStore` (#5) and the Mac `FileCredentialsStore`, because
/// the Mac's login keychain asked for the password after every rebuild (#103). The token never
/// goes in `UserDefaults`, other files or logs (AGENTS.md → Ground rules). Tests and previews use
/// `InMemoryCredentialsStore`.
public protocol CredentialsStore: Sendable {
    /// The signed-in user's token, or `nil` when nobody is signed in.
    func token() throws -> PlexToken?
    func setToken(_ token: PlexToken) throws
    /// Forgets the token. Does nothing when there is none.
    func removeToken() throws
    /// The client identifier, or `nil` before the first sign-in made one.
    func storedClientIdentifier() throws -> String?
    func setClientIdentifier(_ identifier: String) throws
}

extension CredentialsStore {
    /// The client identifier, made and saved on first use. It outlives sign-out: plex.tv lists the
    /// install under Authorized Devices by it, and a new one would add a second entry.
    public func clientIdentifier() throws -> String {
        if let identifier = try storedClientIdentifier() { return identifier }
        let identifier = UUID().uuidString
        try setClientIdentifier(identifier)
        return identifier
    }
}

/// Credentials in memory, for tests and previews. Nothing survives the process.
public final class InMemoryCredentialsStore: CredentialsStore, @unchecked Sendable {
    // @unchecked: every access to the two values goes through `lock`.
    private let lock = NSLock()
    private var storedToken: PlexToken?
    private var identifier: String?

    public init(token: PlexToken? = nil, clientIdentifier: String? = nil) {
        storedToken = token
        identifier = clientIdentifier
    }

    public func token() -> PlexToken? { lock.withLock { storedToken } }
    public func setToken(_ token: PlexToken) { lock.withLock { storedToken = token } }
    public func removeToken() { lock.withLock { storedToken = nil } }
    public func storedClientIdentifier() -> String? { lock.withLock { identifier } }
    public func setClientIdentifier(_ identifier: String) {
        lock.withLock { self.identifier = identifier }
    }
}

/// Credentials in the Keychain, as generic passwords under one service.
///
/// Readable after the first unlock, so playback that starts in the background can still reach the
/// server; never synchronized to iCloud, so the token stays on the device it was issued to, and the
/// client identifier stays unique to the install. On the Mac it uses the data protection keychain,
/// as Apple recommends for new code. That keychain needs an app signed with a team (#24), so a
/// build without one (a local Debug build, `swift test`) falls back to the older file-based login
/// keychain: the token still lives only in a keychain (#61).
public struct KeychainCredentialsStore: CredentialsStore {
    /// The app's service. Tests pass their own, so they never touch the app's items.
    public static let appService = "com.silachev.bsides"
    static let tokenAccount = "plex-token"
    static let clientIdentifierAccount = "plex-client-identifier"

    public let service: String

    /// `StorageLocation.keychainService`: the app's service, or an isolated run's own (#74).
    public init(service: String = StorageLocation.keychainService) {
        self.service = service
    }

    public func token() throws -> PlexToken? {
        try read(Self.tokenAccount).map(PlexToken.init)
    }

    public func setToken(_ token: PlexToken) throws {
        try write(token.value, to: Self.tokenAccount)
    }

    public func removeToken() throws {
        try delete(Self.tokenAccount)
    }

    public func storedClientIdentifier() throws -> String? {
        try read(Self.clientIdentifierAccount)
    }

    public func setClientIdentifier(_ identifier: String) throws {
        try write(identifier, to: Self.clientIdentifierAccount)
    }

    /// Removes both items. Tests use it to clean up; the app never forgets its client identifier.
    func removeAll() throws {
        try delete(Self.tokenAccount)
        try delete(Self.clientIdentifierAccount)
    }

    // MARK: Other accounts

    /// Another secret under the same service, such as the Last.fm session key (#129), with the
    /// same protections and the same login-keychain fallback on an unsigned Mac build.
    func readValue(account: String) throws -> String? { try read(account) }
    func writeValue(_ value: String, account: String) throws { try write(value, to: account) }
    func deleteValue(account: String) throws { try delete(account) }

    // MARK: Keychain calls

    private func query(_ account: String, modern: Bool = true) -> [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecAttrSynchronizable: kCFBooleanFalse as Any,
            // The Mac's modern keychain, which works like the iPhone's; iOS ignores the key.
            kSecUseDataProtectionKeychain: modern,
        ]
    }

    /// Runs `body` against the data protection keychain, and on the Mac again against the login
    /// keychain when the app isn't signed with a team (`errSecMissingEntitlement`, #61).
    private func withKeychain<T>(_ body: (_ modern: Bool) throws -> T) throws -> T {
        do {
            return try body(true)
        } catch PlexError.keychain(errSecMissingEntitlement) {
            #if os(macOS)
                return try body(false)
            #else
                throw PlexError.keychain(errSecMissingEntitlement)
            #endif
        }
    }

    /// Without the entitlement the data protection keychain answers "not found" to reads rather
    /// than an error, so on the Mac a read that finds nothing also looks in the login keychain.
    /// That also lets a team-signed build find what an unsigned one saved.
    private func read(_ account: String) throws -> String? {
        if let value = try withKeychain({ try read(account, modern: $0) }) { return value }
        #if os(macOS)
            return try read(account, modern: false)
        #else
            return nil
        #endif
    }

    private func write(_ value: String, to account: String) throws {
        try withKeychain { try write(value, to: account, modern: $0) }
    }

    /// Deletes from both keychains on the Mac, so sign-out leaves no token in either.
    private func delete(_ account: String) throws {
        try withKeychain { try delete(account, modern: $0) }
        #if os(macOS)
            try delete(account, modern: false)
        #endif
    }

    private func read(_ account: String, modern: Bool) throws -> String? {
        var query = query(account, modern: modern)
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            guard let data = result as? Data, let string = String(data: data, encoding: .utf8)
            else { throw PlexError.keychain(errSecDecode) }
            return string
        case errSecItemNotFound:
            return nil
        default:
            throw PlexError.keychain(status)
        }
    }

    private func write(_ value: String, to account: String, modern: Bool) throws {
        let data = Data(value.utf8)
        let update: [CFString: Any] = [
            kSecValueData: data,
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let status = SecItemUpdate(
            query(account, modern: modern) as CFDictionary, update as CFDictionary)
        switch status {
        case errSecSuccess:
            return
        case errSecItemNotFound:
            var add = query(account, modern: modern)
            add.merge(update) { $1 }
            let added = SecItemAdd(add as CFDictionary, nil)
            guard added == errSecSuccess else { throw PlexError.keychain(added) }
        default:
            throw PlexError.keychain(status)
        }
    }

    private func delete(_ account: String, modern: Bool) throws {
        let status = SecItemDelete(query(account, modern: modern) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw PlexError.keychain(status)
        }
    }
}
