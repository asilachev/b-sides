import Foundation
import Security
import Testing

@testable import BSidesKit

/// docs/plan.md → #5: the token and the client identifier are kept, and sign-out forgets the token.
@Suite("Plex account")
struct PlexAccountTests {
    @Test("The client identifier is made once per install and then reused")
    func clientIdentifierIsStable() throws {
        let store = InMemoryCredentialsStore()
        let first = try store.clientIdentifier()
        #expect(UUID(uuidString: first) != nil)
        #expect(try store.clientIdentifier() == first)
    }

    @Test("Signing in keeps the token in the store")
    func signInKeepsToken() async throws {
        let store = InMemoryCredentialsStore()
        let account = PlexAccount(store: store, transport: FakePlexTV([.offline]))
        #expect(try await !account.isSignedIn)
        try await account.signIn(with: PlexToken(Demo.token))
        #expect(store.token() == PlexToken(Demo.token))
        #expect(try await account.isSignedIn)
    }

    @Test("Signing out removes the token, keeps the client identifier and runs the handlers")
    func signOut() async throws {
        let store = InMemoryCredentialsStore(
            token: PlexToken(Demo.token), clientIdentifier: "demo-client-0001"
        )
        let account = PlexAccount(store: store, transport: FakePlexTV([.offline]))
        let calls = Calls()
        await account.onSignOut { calls.record("library cache") }
        await account.onSignOut { calls.record("downloads") }

        try await account.signOut()

        #expect(store.token() == nil)
        #expect(store.storedClientIdentifier() == "demo-client-0001")
        #expect(calls.names == ["library cache", "downloads"])
    }

    @Test("Only a 401 from plex.tv means the stored token is no longer valid")
    func checkToken() async throws {
        let cases: [(FakePlexTV.Answer, PlexAccount.TokenCheck)] = [
            (.json(200, "{}"), .valid),
            (.json(401, #"{"errors":[{"code":1001}]}"#), .invalid),
            (.json(503, "{}"), .unknown),
            (.offline, .unknown),
        ]
        for (answer, expected) in cases {
            let plexTV = FakePlexTV([answer])
            let account = PlexAccount(
                store: InMemoryCredentialsStore(token: PlexToken(Demo.token)), transport: plexTV
            )
            #expect(await account.checkToken(identity: Demo.identity) == expected)
            let request = try #require(plexTV.requests.first)
            #expect(request.url?.absoluteString == "https://plex.tv/api/v2/user")
            #expect(request.value(forHTTPHeaderField: "X-Plex-Token") == Demo.token)
        }
        let empty = PlexAccount(store: InMemoryCredentialsStore(), transport: FakePlexTV([.offline]))
        #expect(await empty.checkToken(identity: Demo.identity) == .missing)
    }

    @Test("The token never shows when printed, dumped or in an error")
    func tokenIsRedacted() {
        let token = PlexToken(Demo.token)
        var dumped = ""
        dump(token, to: &dumped)
        let texts = [
            "\(token)", String(reflecting: token), dumped, "\(PlexPINState.approved(token))",
        ] + [PlexError.invalidResponse, .unexpectedStatus(401), .pinExpired, .keychain(-25300)]
            .map { "\($0)" }
        for text in texts {
            #expect(!text.contains(Demo.token), "\(text)")
        }
    }

    /// Records the handlers' calls in order.
    final class Calls: @unchecked Sendable {
        // @unchecked: every access to `list` goes through `lock`.
        private let lock = NSLock()
        private var list: [String] = []
        var names: [String] { lock.withLock { list } }
        func record(_ name: String) { lock.withLock { list.append(name) } }
    }
}

/// The real Keychain, under a test-only service so the app's items are never touched.
@Suite("Keychain credentials", .serialized)
struct KeychainCredentialsStoreTests {
    static let store = KeychainCredentialsStore(service: "com.silachev.bsides.tests")

    /// The data protection keychain needs a signed app with a team (#24). On the Mac an unsigned
    /// `swift test` run falls back to the login keychain (#61), so the test runs there; it's
    /// skipped only where no keychain takes the item at all (`errSecMissingEntitlement`).
    static let keychainAvailable: Bool = {
        do {
            try store.setClientIdentifier("probe")
            try store.removeAll()
            return true
        } catch PlexError.keychain(errSecMissingEntitlement) {
            return false
        } catch {
            // Any other failure is a bug: run the test so it shows.
            return true
        }
    }()

    @Test(
        "The Keychain keeps the token and the client identifier, and sign-out removes the token",
        .enabled(
            if: keychainAvailable,
            "The data protection keychain refuses unsigned test runs (errSecMissingEntitlement)"
        )
    )
    func keychainRoundTrip() throws {
        let store = Self.store
        defer { try? store.removeAll() }
        #expect(try store.token() == nil)

        try store.setToken(PlexToken(Demo.token))
        let identifier = try store.clientIdentifier()
        #expect(try store.token() == PlexToken(Demo.token))
        try store.setToken(PlexToken("demo-token-2"))
        #expect(try store.token() == PlexToken("demo-token-2"), "A second sign-in replaces the token")

        try store.removeToken()
        #expect(try store.token() == nil)
        #expect(try store.clientIdentifier() == identifier)
    }

    #if os(macOS)
        @Test(
            "The Mac moves Keychain items it can read without a prompt into the file, then deletes them",
            .enabled(
                if: keychainAvailable,
                "The data protection keychain refuses unsigned test runs (errSecMissingEntitlement)"
            )
        )
        func legacyKeychainMigration() throws {
            // The test run saved these items itself, so the Keychain lets it read them silently.
            let store = Self.store
            defer { try? store.removeAll() }
            try store.setToken(PlexToken(Demo.token))
            try store.setClientIdentifier("demo-client-0001")
            let folder = FileCredentialsStoreTests.Folder()

            let file = FileCredentialsStore(
                file: folder.file, legacy: LegacyKeychainCredentials(service: store.service))
            #expect(try file.token() == PlexToken(Demo.token))
            #expect(try file.clientIdentifier() == "demo-client-0001")
            #expect(try store.token() == nil, "The Keychain item is deleted once it's in the file")
            #expect(try store.storedClientIdentifier() == nil)
        }
    #endif
}
