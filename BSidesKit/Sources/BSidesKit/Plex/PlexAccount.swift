import Foundation

/// The user's plex.tv account on this device: whether they're signed in, signing in, and signing
/// out (#5).
///
/// Sign-in runs `PlexSignIn`'s PIN flow and keeps the token in the `CredentialsStore`. Sign-out
/// forgets the token and then runs every sign-out handler, which is where the library cache (#7)
/// and downloads drop the user's data.
public actor PlexAccount {
    /// Work to do when the user signs out, such as removing the cached library.
    public typealias SignOutHandler = @Sendable () async -> Void

    private let store: any CredentialsStore
    private let transport: any HTTPTransport
    private var signOutHandlers: [SignOutHandler] = []

    public init(store: any CredentialsStore, transport: any HTTPTransport = URLSessionTransport()) {
        self.store = store
        self.transport = transport
    }

    /// The signed-in user's token, or `nil` when nobody is signed in.
    public func token() throws -> PlexToken? {
        try store.token()
    }

    public var isSignedIn: Bool {
        get throws { try store.token() != nil }
    }

    /// The identity for this install, with the client identifier from the store (made on first
    /// use). The app passes its version and the device's kind and name.
    public func identity(version: String, device: String, deviceName: String) throws
        -> PlexClientIdentity
    {
        .current(
            clientIdentifier: try store.clientIdentifier(),
            version: version,
            device: device,
            deviceName: deviceName
        )
    }

    /// Keeps the token from an approved PIN (`PlexSignIn.waitForApproval(of:)`).
    public func signIn(with token: PlexToken) throws {
        try store.setToken(token)
    }

    /// Runs `handler` on every sign-out, after the token is gone.
    public func onSignOut(_ handler: @escaping SignOutHandler) {
        signOutHandlers.append(handler)
    }

    /// Forgets the token, then runs the sign-out handlers in the order they were added. The client
    /// identifier stays, so signing in again doesn't add a second device at plex.tv.
    public func signOut() async throws {
        try store.removeToken()
        for handler in signOutHandlers {
            await handler()
        }
    }

    /// Whether plex.tv still accepts the stored token. Only a 401 means it doesn't: any other
    /// answer, or no answer, isn't a reason to sign the user out (Plex's API docs → Traditional
    /// Token Authentication, step 3).
    public func checkToken(identity: PlexClientIdentity) async -> TokenCheck {
        guard let token = try? store.token() else { return .missing }
        let request = identity.request(PlexSignIn.apiBase.appending(path: "user"), token: token)
        guard let (_, response) = try? await transport.send(request) else { return .unknown }
        switch response.statusCode {
        case 200..<300: return .valid
        case 401: return .invalid
        default: return .unknown
        }
    }

    /// What `checkToken(identity:)` found.
    public enum TokenCheck: Hashable, Sendable {
        /// plex.tv accepted the token.
        case valid
        /// plex.tv rejected it: the user signed this device out at plex.tv, or changed password.
        case invalid
        /// No token is stored.
        case missing
        /// plex.tv didn't say, such as when the network is down. Keep the token.
        case unknown
    }
}
