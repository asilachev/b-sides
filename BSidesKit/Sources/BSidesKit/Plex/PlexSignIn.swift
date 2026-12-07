import Foundation

/// A PIN from plex.tv: the user approves it on plex.tv's sign-in page, and then it carries the
/// token (Plex's API docs → Traditional Token Authentication; docs/plan.md → #5).
public struct PlexPIN: Hashable, Sendable {
    /// The PIN's id, for polling.
    public let id: Int
    /// The code that goes into the sign-in page's URL.
    public let code: String
    /// When plex.tv stops accepting the PIN, on this device's clock.
    public let expiresAt: Date

    public init(id: Int, code: String, expiresAt: Date) {
        self.id = id
        self.code = code
        self.expiresAt = expiresAt
    }
}

/// Where a PIN stands.
public enum PlexPINState: Hashable, Sendable {
    /// The user hasn't approved it yet.
    case waiting
    /// The user approved it, and this is their token.
    case approved(PlexToken)
    /// It ran out; sign in has to start again with a new PIN.
    case expired
}

/// Signs in with plex.tv's PIN flow: create a PIN, open the sign-in page, poll until the PIN
/// carries a token (#5).
///
/// This is the flow Plex calls legacy; its JWT flow is a follow-up (docs/research.md → Plex
/// sign-in). The clock and the sleep are injected so tests run the whole flow without waiting.
public struct PlexSignIn: Sendable {
    /// plex.tv's API. Not configurable: the app talks to no other service (AGENTS.md → Ground
    /// rules).
    static let apiBase = URL(string: "https://plex.tv/api/v2")!
    /// The page where the user approves the PIN.
    static let authPage = "https://app.plex.tv/auth"
    /// How long a PIN lasts when plex.tv doesn't say. Its real lifetime isn't documented, so the
    /// response's `expiresIn` wins.
    static let fallbackLifetime: TimeInterval = 30 * 60

    public let identity: PlexClientIdentity
    private let transport: any HTTPTransport
    /// How often to ask plex.tv about the PIN. Plex asks for "once per second".
    public let pollInterval: Duration
    private let now: @Sendable () -> Date
    private let sleep: @Sendable (Duration) async throws -> Void

    public init(
        identity: PlexClientIdentity,
        transport: any HTTPTransport = URLSessionTransport(),
        pollInterval: Duration = .seconds(1),
        now: @escaping @Sendable () -> Date = { Date() },
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.identity = identity
        self.transport = transport
        self.pollInterval = pollInterval
        self.now = now
        self.sleep = sleep
    }

    // MARK: The flow

    /// Asks plex.tv for a new strong PIN: a long code with a longer life, for a sign-in page the
    /// user doesn't type into.
    public func createPIN() async throws -> PlexPIN {
        var components = URLComponents(
            url: Self.apiBase.appending(path: "pins"),
            resolvingAgainstBaseURL: false
        )!
        components.queryItems = [URLQueryItem(name: "strong", value: "true")]
        let request = identity.request(components.url!, method: "POST")
        let (data, response) = try await transport.send(request)
        guard (200..<300).contains(response.statusCode) else {
            throw PlexError.unexpectedStatus(response.statusCode)
        }
        let body = try decode(data)
        guard let id = body.id, let code = body.code else { throw PlexError.invalidResponse }
        return PlexPIN(id: id, code: code, expiresAt: expiry(of: body))
    }

    /// The plex.tv page where the user signs in and approves `pin`, to open in the system browser
    /// sheet. Its parameters live in the fragment, after `#?` (Plex's API docs → Traditional Token
    /// Authentication, step 5).
    public func authURL(for pin: PlexPIN) -> URL {
        let parameters = [
            ("clientID", identity.clientIdentifier),
            ("code", pin.code),
            ("context[device][product]", PlexClientIdentity.product),
        ]
        let fragment = parameters.map { "\(Self.encode($0))=\(Self.encode($1))" }
            .joined(separator: "&")
        return URL(string: "\(Self.authPage)#?\(fragment)")!
    }

    /// Asks plex.tv once where `pin` stands.
    public func check(_ pin: PlexPIN) async throws -> PlexPINState {
        let url = Self.apiBase.appending(path: "pins/\(pin.id)")
        let (data, response) = try await transport.send(identity.request(url))
        switch response.statusCode {
        case 200..<300:
            let body = try decode(data)
            if let token = body.authToken, !token.isEmpty { return .approved(PlexToken(token)) }
            return now() >= pin.expiresAt ? .expired : .waiting
        case 404, 410:
            // plex.tv forgets a PIN once it runs out.
            return .expired
        default:
            throw PlexError.unexpectedStatus(response.statusCode)
        }
    }

    /// Polls `pin` every `pollInterval` until the user approves it, and returns the token.
    ///
    /// Throws `PlexError.pinExpired` when the PIN runs out, and `CancellationError` when the task
    /// is cancelled, such as when the user closes the sign-in sheet. A dropped connection doesn't
    /// end the wait: the phone may be switching networks while the user signs in.
    public func waitForApproval(of pin: PlexPIN) async throws -> PlexToken {
        var interval = pollInterval
        while true {
            try Task.checkCancellation()
            do {
                switch try await check(pin) {
                case .approved(let token): return token
                case .expired: throw PlexError.pinExpired
                case .waiting: interval = pollInterval
                }
            } catch PlexError.unexpectedStatus(429) {
                // Rate limited: back off, up to half a minute (docs/research.md → Plex sign-in).
                interval = min(interval * 2, .seconds(30))
            } catch is URLError {
                // Offline for now; ask again.
            }
            // Neither a 429 nor a dropped connection says the PIN expired, so the clock does.
            if now() >= pin.expiresAt { throw PlexError.pinExpired }
            try await sleep(interval)
        }
    }

    // MARK: Decoding

    /// The fields of plex.tv's PIN response that sign-in reads.
    private struct PINBody: Decodable {
        var id: Int?
        var code: String?
        var expiresIn: Double?
        var authToken: String?
    }

    private func decode(_ data: Data) throws -> PINBody {
        do {
            return try JSONDecoder().decode(PINBody.self, from: data)
        } catch {
            throw PlexError.invalidResponse
        }
    }

    /// When the PIN runs out. `expiresIn` counts from now, so a device clock that's off doesn't
    /// end the wait early, as comparing with plex.tv's `expiresAt` would.
    private func expiry(of body: PINBody) -> Date {
        now().addingTimeInterval(body.expiresIn ?? Self.fallbackLifetime)
    }

    /// Percent-encodes a fragment key or value, `[` and `]` included, as plex.tv's own example
    /// does: `context%5Bdevice%5D%5Bproduct%5D`.
    /// RFC 3986's unreserved characters, ASCII only: `CharacterSet.alphanumerics` would let
    /// non-ASCII letters through unencoded.
    private static let unreserved = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
    )

    private static func encode(_ string: String) -> String {
        string.addingPercentEncoding(withAllowedCharacters: unreserved) ?? string
    }
}
