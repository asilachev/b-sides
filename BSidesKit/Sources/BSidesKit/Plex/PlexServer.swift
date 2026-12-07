import Foundation

/// One way to reach a Plex server, as plex.tv lists it under the server's `connections`
/// (docs/research.md → Plex servers, #6).
public struct PlexConnection: Codable, Hashable, Sendable {
    /// `https` or `http`.
    public let scheme: String
    public let address: String
    public let port: Int
    /// Where requests go: a `plex.direct` name for https, which carries a valid certificate.
    public let uri: URL
    /// On the same network as the server, by plex.tv's reckoning.
    public let isLocal: Bool
    /// Through Plex's relay, which limits bandwidth: the last resort.
    public let isRelay: Bool
    public let isIPv6: Bool

    public init(
        scheme: String,
        address: String,
        port: Int,
        uri: URL,
        isLocal: Bool,
        isRelay: Bool,
        isIPv6: Bool
    ) {
        self.scheme = scheme
        self.address = address
        self.port = port
        self.uri = uri
        self.isLocal = isLocal
        self.isRelay = isRelay
        self.isIPv6 = isIPv6
    }

    enum CodingKeys: String, CodingKey {
        case scheme = "protocol"
        case address, port, uri
        case isLocal = "local"
        case isRelay = "relay"
        case isIPv6 = "IPv6"
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        scheme = try container.decodeIfPresent(String.self, forKey: .scheme) ?? "https"
        address = try container.decodeIfPresent(String.self, forKey: .address) ?? ""
        port = try container.decodeIfPresent(Int.self, forKey: .port) ?? 32400
        uri = try container.decode(URL.self, forKey: .uri)
        isLocal = try container.decodeIfPresent(Bool.self, forKey: .isLocal) ?? false
        isRelay = try container.decodeIfPresent(Bool.self, forKey: .isRelay) ?? false
        isIPv6 = try container.decodeIfPresent(Bool.self, forKey: .isIPv6) ?? false
    }

    /// Where this connection stands in the preference order, lower first: local before remote
    /// before relay, https before http, IPv4 before IPv6. Plex's docs: "Connections labeled as
    /// local should be preferred over those that are not, and relay should only be used as a last
    /// resort" (docs/research.md → Plex servers).
    var rank: (Int, Int, Int) {
        let tier = isRelay ? 2 : isLocal ? 0 : 1
        return (tier, scheme == "https" ? 0 : 1, isIPv6 ? 1 : 0)
    }
}

/// A Plex Media Server the user can reach through their plex.tv account: their own or one shared
/// with them.
public struct PlexServer: Hashable, Sendable, Identifiable {
    public let name: String
    /// The server's machine identifier, stable across renames and addresses.
    public let clientIdentifier: String
    /// The token for this server, which differs from the user's plex.tv token on a shared server.
    /// A `PlexToken`, so printing a server never shows it.
    public let accessToken: PlexToken
    /// Whether the user owns the server, rather than having it shared with them.
    public let isOwned: Bool
    /// Whether plex.tv saw the server recently. It can lag, so B-Sides still tries to connect.
    public let isPresent: Bool
    /// The server refuses plain http, so B-Sides doesn't offer it.
    public let httpsRequired: Bool
    /// The owner's name on a shared server.
    public let ownerName: String?
    public let connections: [PlexConnection]

    public var id: String { clientIdentifier }

    public init(
        name: String,
        clientIdentifier: String,
        accessToken: PlexToken,
        isOwned: Bool,
        isPresent: Bool,
        httpsRequired: Bool = false,
        ownerName: String? = nil,
        connections: [PlexConnection]
    ) {
        self.name = name
        self.clientIdentifier = clientIdentifier
        self.accessToken = accessToken
        self.isOwned = isOwned
        self.isPresent = isPresent
        self.httpsRequired = httpsRequired
        self.ownerName = ownerName
        self.connections = connections
    }

    /// Every connection to try, best first (`PlexConnection.rank`).
    ///
    /// For each local https connection the plain `http://address:port` follows it, unless the
    /// server requires https: a router with DNS rebinding protection blocks the `plex.direct`
    /// names that point at a private address, and the plain address still works on the LAN. The
    /// app needs an App Transport Security exception for local networking to use them (#48).
    public var candidates: [PlexConnection] {
        var all = connections
        if !httpsRequired {
            for connection in connections
            where connection.isLocal && !connection.isRelay && connection.scheme == "https" {
                let host = connection.isIPv6 ? "[\(connection.address)]" : connection.address
                guard !connection.address.isEmpty,
                    let uri = URL(string: "http://\(host):\(connection.port)"),
                    !all.contains(where: { $0.uri == uri })
                else { continue }
                all.append(
                    PlexConnection(
                        scheme: "http", address: connection.address, port: connection.port,
                        uri: uri, isLocal: true, isRelay: false, isIPv6: connection.isIPv6
                    ))
            }
        }
        // Sorted by rank, keeping plex.tv's order within a rank.
        return all.enumerated()
            .sorted {
                let (a, b) = ($0.element.rank, $1.element.rank)
                return (a.0, a.1, a.2, $0.offset) < (b.0, b.1, b.2, $1.offset)
            }
            .map(\.element)
    }
}

/// One device in plex.tv's resources list, as decoded; `PlexServers` keeps the servers.
struct PlexResource: Decodable {
    let name: String
    let clientIdentifier: String
    let provides: String?
    let accessToken: String?
    let owned: Bool?
    let presence: Bool?
    let httpsRequired: Bool?
    let sourceTitle: String?
    let connections: [PlexConnection]?

    /// `provides` is a comma list, such as `server` or `client,player`.
    var isServer: Bool {
        (provides ?? "").split(separator: ",").contains {
            $0.trimmingCharacters(in: .whitespaces) == "server"
        }
    }

    var server: PlexServer? {
        guard isServer, let accessToken, !accessToken.isEmpty else { return nil }
        return PlexServer(
            name: name,
            clientIdentifier: clientIdentifier,
            accessToken: PlexToken(accessToken),
            isOwned: owned ?? false,
            isPresent: presence ?? false,
            httpsRequired: httpsRequired ?? false,
            ownerName: sourceTitle,
            connections: connections ?? []
        )
    }
}

/// Lists the Plex servers the signed-in user can reach, from plex.tv (#6).
public struct PlexServers: Sendable {
    /// plex.tv's resources list, with https, relay and IPv6 connections (Plex's API docs →
    /// Talking to PMS).
    static let resourcesURL = URL(
        string:
            "https://clients.plex.tv/api/v2/resources?includeHttps=1&includeRelay=1&includeIPv6=1"
    )!

    public let identity: PlexClientIdentity
    private let transport: any HTTPTransport

    public init(identity: PlexClientIdentity, transport: any HTTPTransport = URLSessionTransport()) {
        self.identity = identity
        self.transport = transport
    }

    /// The user's servers, owned ones first, then by name. Players and other devices on the
    /// account are left out, and so is a server without a token, which B-Sides couldn't use.
    public func servers(token: PlexToken) async throws -> [PlexServer] {
        let (data, response) = try await transport.send(
            identity.request(Self.resourcesURL, token: token))
        switch response.statusCode {
        case 200..<300: break
        case 401: throw PlexError.unauthorized
        default: throw PlexError.unexpectedStatus(response.statusCode)
        }
        guard let resources = try? JSONDecoder().decode([PlexResource].self, from: data) else {
            throw PlexError.invalidResponse
        }
        return resources.compactMap(\.server).sorted {
            ($0.isOwned ? 0 : 1, $0.name.localizedLowercase)
                < ($1.isOwned ? 0 : 1, $1.name.localizedLowercase)
        }
    }
}
