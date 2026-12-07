import Foundation
import Security

/// Where the plex.tv token and the per-install client identifier live.
///
/// The app uses `KeychainCredentialsStore`: the token lives in the Keychain only, never in
/// `UserDefaults`, files or logs (AGENTS.md → Ground rules, #5). Tests and previews use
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
/// as Apple recommends for new code, rather than the older file-based login keychain.
public struct KeychainCredentialsStore: CredentialsStore {
    /// The app's service. Tests pass their own, so they never touch the app's items.
    public static let appService = "com.silachev.bsides"
    static let tokenAccount = "plex-token"
    static let clientIdentifierAccount = "plex-client-identifier"

    public let service: String

    public init(service: String = Self.appService) {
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

    // MARK: Keychain calls

    private func query(_ account: String) -> [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecAttrSynchronizable: kCFBooleanFalse as Any,
            // The Mac's modern keychain, which works like the iPhone's; iOS ignores the key.
            // It needs a signed app with a team (#24); `swift test` has neither (see the tests).
            kSecUseDataProtectionKeychain: true,
        ]
    }

    private func read(_ account: String) throws -> String? {
        var query = query(account)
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

    private func write(_ value: String, to account: String) throws {
        let data = Data(value.utf8)
        let update: [CFString: Any] = [
            kSecValueData: data,
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let status = SecItemUpdate(query(account) as CFDictionary, update as CFDictionary)
        switch status {
        case errSecSuccess:
            return
        case errSecItemNotFound:
            var add = query(account)
            add.merge(update) { $1 }
            let added = SecItemAdd(add as CFDictionary, nil)
            guard added == errSecSuccess else { throw PlexError.keychain(added) }
        default:
            throw PlexError.keychain(status)
        }
    }

    private func delete(_ account: String) throws {
        let status = SecItemDelete(query(account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw PlexError.keychain(status)
        }
    }
}
