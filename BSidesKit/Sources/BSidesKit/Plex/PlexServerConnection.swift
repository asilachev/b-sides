import Foundation

/// Where B-Sides stands with a server, in words the app can show (#6: "a server that's offline
/// says so in words").
public enum PlexServerStatus: Hashable, Sendable {
    /// Trying the server's connections.
    case connecting
    /// Talking to the server through this connection.
    case connected(PlexConnection)
    /// The server answered 503: it is starting up or migrating its database, and answers nothing
    /// else until it's done. `retryAfter` is its `Retry-After`, in seconds, when it sends one
    /// (Plex's API docs → Maintenance; docs/research.md → Plex servers).
    case startingUp(retryAfter: Int?)
    /// No connection answered.
    case offline
    /// The server refused its token (401): its owner stopped sharing it, or the token changed.
    case unauthorized

    /// What to tell the user about the server called `serverName`.
    public func message(serverName name: String) -> String {
        switch self {
        case .connecting:
            "Looking for \(name)…"
        case .connected(let connection) where connection.isRelay:
            "Connected to \(name) through Plex’s relay, so music may take longer to start."
        case .connected:
            "Connected to \(name)."
        case .startingUp(let seconds?) where seconds > 0:
            "\(name) is starting up. Try again in \(seconds) \(seconds == 1 ? "second" : "seconds")."
        case .startingUp:
            "\(name) is starting up. Try again in a moment."
        case .offline:
            "Can’t reach \(name). It may be asleep or offline."
        case .unauthorized:
            "\(name) didn’t accept your Plex account. Sign in again, or ask its owner to share it again."
        }
    }
}

/// Talks to one Plex server: picks the best connection that answers, sends requests to it with the
/// server's own token, and moves to the next one when it stops answering (#6).
///
/// The choice: every candidate (`PlexServer.candidates`, local before remote before relay, https
/// before http) is probed at once with `GET /identity`, and the best-ranked one that answers wins,
/// even when a worse one answered first. A local connection is the fastest for music and the relay
/// limits bandwidth, so waiting a moment for a better connection beats taking the quickest reply;
/// the short probe timeout bounds the wait. Probing concurrently means a dead local address costs
/// one timeout, not one per candidate.
public actor PlexServerConnection {
    public let server: PlexServer
    private let identity: PlexClientIdentity
    private let transport: any HTTPTransport
    /// How long a probe waits for an answer before the connection counts as dead.
    public let probeTimeout: TimeInterval

    public private(set) var status: PlexServerStatus = .connecting
    /// The connection requests go to, once one has answered.
    public private(set) var current: PlexConnection?
    /// The probing under way, so requests that fail together share one reconnect.
    private var probing: Task<PlexServerStatus, Never>?

    public init(
        server: PlexServer,
        identity: PlexClientIdentity,
        transport: any HTTPTransport = URLSessionTransport(),
        probeTimeout: TimeInterval = 5
    ) {
        self.server = server
        self.identity = identity
        self.transport = transport
        self.probeTimeout = probeTimeout
    }

    /// The status in words, for the server's name.
    public var statusMessage: String { status.message(serverName: server.name) }

    /// Connects if there's no connection yet, and returns the status.
    @discardableResult
    public func connect() async -> PlexServerStatus {
        if current != nil { return status }
        return await reconnect()
    }

    /// Drops the current connection and probes every candidate again. Requests call it when their
    /// connection stops answering; the app can call it when the network changes.
    @discardableResult
    public func reconnect() async -> PlexServerStatus {
        if let probing { return await probing.value }
        current = nil
        status = .connecting
        let task = Task { await self.probeAll() }
        probing = task
        let result = await task.value
        probing = nil
        return result
    }

    /// The server's music sections (type `artist`). Several can be merged into one shelf
    /// (`PlexLibraryChoice`).
    public func musicSections() async throws -> [PlexSection] {
        let data = try await get("library/sections")
        guard
            let response = try? JSONDecoder().decode(
                PlexResponse<PlexPage<PlexSection>>.self, from: data)
        else { throw PlexError.invalidResponse }
        return response.mediaContainer.items.filter(\.isMusic)
    }

    /// A GET for `path`, with no query or extra headers.
    func get(_ path: String) async throws -> Data {
        try await data(for: path)
    }

    /// Sends a GET for `path`, with `query` and extra `headers`, to the current connection, with
    /// the server's token as a header. When no answer comes, it reconnects and tries once more on
    /// whatever connection answers then. `PlexServerLibrary` (#47) sends every request through it.
    func data(
        for path: String, method: String = "GET", query: [URLQueryItem] = [],
        headers: [String: String] = [:]
    ) async throws -> Data {
        let connection = try await usableConnection()
        do {
            return try await send(
                path, method: method, query: query, headers: headers, to: connection)
        } catch Unanswered.unanswered {
            try Task.checkCancellation()
            await reconnect()
            let next = try await usableConnection()
            do {
                return try await send(
                    path, method: method, query: query, headers: headers, to: next)
            } catch Unanswered.unanswered {
                current = nil
                status = .offline
                throw PlexError.serverUnreachable
            }
        }
    }

    /// Where to stream a track from (#43): the connection that answers now, connecting first if
    /// there is none, with the server's own token and this install's id for the transcoder.
    /// The player can't follow a failover mid-track, so each track asks again.
    public func streamServer() async throws -> PlexStream.Server {
        let connection = try await usableConnection()
        return PlexStream.Server(
            url: connection.uri, token: server.accessToken,
            clientIdentifier: identity.clientIdentifier)
    }

    // MARK: Requests

    /// No response arrived: the connection stopped answering.
    private enum Unanswered: Error { case unanswered }

    private func usableConnection() async throws -> PlexConnection {
        if current == nil { await connect() }
        if let current { return current }
        if status == .unauthorized { throw PlexError.unauthorized }
        throw PlexError.serverUnreachable
    }

    /// Sends `method` to `path` with `query`, such as `PUT /:/scrobble` (#11), with the same
    /// failover as a read. The token goes as a header, never in the URL, so `query` must not hold
    /// it; `headers` are added to the identity's.
    @discardableResult
    public func send(
        _ method: String, _ path: String, query: [URLQueryItem] = [],
        headers: [String: String] = [:]
    ) async throws -> Data {
        try await data(for: path, method: method, query: query, headers: headers)
    }

    private func send(
        _ path: String, method: String, query: [URLQueryItem], headers: [String: String],
        to connection: PlexConnection
    ) async throws -> Data {
        var request = identity.request(
            Self.url(connection.uri.appending(path: path), query: query), method: method,
            token: server.accessToken)
        for (name, value) in headers {
            request.setValue(value, forHTTPHeaderField: name)
        }
        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await transport.send(request)
        } catch {
            throw Unanswered.unanswered
        }
        switch response.statusCode {
        case 200..<300:
            status = .connected(connection)
            return data
        case 503:
            let retryAfter = Self.retryAfter(response)
            status = .startingUp(retryAfter: retryAfter)
            throw PlexError.serverStartingUp(retryAfter: retryAfter)
        case 401:
            status = .unauthorized
            throw PlexError.unauthorized
        case 404:
            throw PlexError.notFound(path)
        default:
            throw PlexError.unexpectedStatus(response.statusCode)
        }
    }

    /// `url` with `query`, every name and value percent-encoded down to the unreserved characters:
    /// Plex's filters put operators in the name (`updatedAt>>=`), and a cover's `url` value is a
    /// path, so `>`, `/` and `,` never go out raw (docs/research.md → Plex API).
    static func url(_ url: URL, query: [URLQueryItem]) -> URL {
        guard !query.isEmpty,
            var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { return url }
        let unreserved = CharacterSet(
            charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        func encode(_ text: String) -> String {
            text.addingPercentEncoding(withAllowedCharacters: unreserved) ?? text
        }
        components.percentEncodedQueryItems = query.map {
            URLQueryItem(name: encode($0.name), value: $0.value.map(encode))
        }
        return components.url ?? url
    }

    /// `Retry-After` in seconds. Plex sends seconds; an HTTP date counts as no hint.
    static func retryAfter(_ response: HTTPURLResponse) -> Int? {
        response.value(forHTTPHeaderField: "Retry-After")
            .flatMap { Int($0.trimmingCharacters(in: .whitespaces)) }
    }

    // MARK: Probing

    /// What one probe found.
    enum Probe: Hashable, Sendable {
        /// The server answered `/identity` with its own machine identifier.
        case answered
        /// The server answered 503: reachable, but starting up.
        case startingUp(retryAfter: Int?)
        /// The server refused the token.
        case unauthorized
        /// No answer, a different server, or an answer B-Sides doesn't understand.
        case failed

        var isUsable: Bool {
            switch self {
            case .answered, .startingUp: true
            case .unauthorized, .failed: false
            }
        }
    }

    private func probeAll() async -> PlexServerStatus {
        let candidates = server.candidates
        let server = server
        let identity = identity
        let transport = transport
        let timeout = probeTimeout
        var results = [Probe?](repeating: nil, count: candidates.count)
        var winner: Int?
        await withTaskGroup(of: (Int, Probe).self) { group in
            for (index, candidate) in candidates.enumerated() {
                group.addTask {
                    let probe = await Self.probe(
                        candidate, of: server, identity: identity, transport: transport,
                        timeout: timeout)
                    return (index, probe)
                }
            }
            for await (index, probe) in group {
                results[index] = probe
                if let best = Self.best(results) {
                    winner = best
                    group.cancelAll()
                    break
                }
            }
        }
        if let winner, let probe = results[winner] {
            current = candidates[winner]
            if case .startingUp(let retryAfter) = probe {
                status = .startingUp(retryAfter: retryAfter)
            } else {
                status = .connected(candidates[winner])
            }
        } else {
            current = nil
            status = results.contains(.unauthorized) ? .unauthorized : .offline
        }
        return status
    }

    /// The best-ranked usable candidate, once every better-ranked one has failed; `nil` while a
    /// better one is still being probed, or when none is usable.
    static func best(_ results: [Probe?]) -> Int? {
        for (index, result) in results.enumerated() {
            guard let result else { return nil }
            if result.isUsable { return index }
        }
        return nil
    }

    static func probe(
        _ connection: PlexConnection,
        of server: PlexServer,
        identity: PlexClientIdentity,
        transport: any HTTPTransport,
        timeout: TimeInterval
    ) async -> Probe {
        var request = identity.request(
            connection.uri.appending(path: "identity"), token: server.accessToken)
        request.timeoutInterval = timeout
        guard let (data, response) = try? await transport.send(request) else { return .failed }
        switch response.statusCode {
        case 200..<300:
            // Another server can sit at a stale address, so check it's the one we want.
            let answer = try? JSONDecoder().decode(
                PlexResponse<PlexServerIdentity>.self, from: data)
            return answer?.mediaContainer.machineIdentifier == server.clientIdentifier
                ? .answered : .failed
        case 503:
            return .startingUp(retryAfter: retryAfter(response))
        case 401:
            return .unauthorized
        default:
            return .failed
        }
    }
}

/// The answer to `GET /identity`.
struct PlexServerIdentity: Decodable, Sendable {
    let machineIdentifier: String?
}
