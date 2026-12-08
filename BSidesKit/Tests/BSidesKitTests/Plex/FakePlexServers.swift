import Foundation

@testable import BSidesKit

/// A stand-in for plex.tv and the Plex servers behind it: answers each URL from a table that a
/// test can change mid-way, such as to make a connection die, and records what it was sent (#6).
/// A URL that isn't in the table doesn't answer.
final class FakePlexNetwork: HTTPTransport, @unchecked Sendable {
    /// One scripted answer.
    enum Answer {
        /// A status, a JSON body and extra headers.
        case json(Int, String, headers: [String: String] = [:])
        /// The same answer, after a real pause, to make one connection slower than another.
        indirect case slow(Duration, Answer)
        /// One answer per page, picked by the request's `X-Plex-Container-Start` header (#47);
        /// a page that isn't listed doesn't answer.
        indirect case pages([Int: Answer])
        /// `answer` when the request's query holds `query`, such as `format=xml`, else
        /// `otherwise` (#80: lyrics asked again as XML).
        indirect case whenQuery(String, Answer, otherwise: Answer)
        /// No answer: the connection is down.
        case offline
    }

    // @unchecked: every access to `routes` and `sent` goes through `lock`.
    private let lock = NSLock()
    private var routes: [String: Answer] = [:]
    private var sent: [URLRequest] = []

    var requests: [URLRequest] { lock.withLock { sent } }

    /// Answers requests to `url` (without its query) with `answer` from now on.
    func route(_ url: String, _ answer: Answer) {
        lock.withLock { routes[url] = answer }
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = request.url!
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        components.query = nil
        let key = components.string!
        let answer = lock.withLock {
            sent.append(request)
            return routes[key] ?? .offline
        }
        return try await respond(answer, to: request)
    }

    private func respond(
        _ answer: Answer, to request: URLRequest
    ) async throws -> (Data, HTTPURLResponse) {
        let url = request.url!
        switch answer {
        case .offline:
            throw URLError(.timedOut)
        case .slow(let pause, let answer):
            try await Task.sleep(for: pause)
            return try await respond(answer, to: request)
        case .whenQuery(let query, let answer, let otherwise):
            let matches = url.query()?.contains(query) ?? false
            return try await respond(matches ? answer : otherwise, to: request)
        case .pages(let pages):
            let start = request.value(forHTTPHeaderField: "X-Plex-Container-Start").flatMap(Int.init)
            return try await respond(pages[start ?? 0] ?? .offline, to: request)
        case .json(let status, let body, let headers):
            let response = HTTPURLResponse(
                url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers
            )!
            return (Data(body.utf8), response)
        }
    }
}

/// A made-up server and its answers (AGENTS.md → Demo data only in the repo). Addresses come from
/// the documentation ranges (RFC 5737) and a private LAN range.
enum DemoServer {
    static let name = "Demo Server"
    static let machineID = "demo-machine-0001"
    static let serverToken = "demo-server-token-not-real"

    static let local = "https://192-168-1-20.demo.plex.direct:32400"
    static let localHTTP = "http://192.168.1.20:32400"
    static let remote = "https://203-0-113-10.demo.plex.direct:32400"
    static let relay = "https://198-51-100-7.demo.plex.direct:8443"

    static let resourcesURL = "https://clients.plex.tv/api/v2/resources"

    /// plex.tv's resources list: an owned server, a shared one, a player, and a server without a
    /// token.
    static let resources = """
        [
          {"name":"Demo Server","product":"Plex Media Server","clientIdentifier":"demo-machine-0001",
           "provides":"server","accessToken":"demo-server-token-not-real","owned":true,
           "presence":true,"httpsRequired":false,"sourceTitle":null,
           "connections":[
             {"protocol":"https","address":"198.51.100.7","port":8443,
              "uri":"https://198-51-100-7.demo.plex.direct:8443","local":false,"relay":true,"IPv6":false},
             {"protocol":"https","address":"203.0.113.10","port":32400,
              "uri":"https://203-0-113-10.demo.plex.direct:32400","local":false,"relay":false,"IPv6":false},
             {"protocol":"https","address":"192.168.1.20","port":32400,
              "uri":"https://192-168-1-20.demo.plex.direct:32400","local":true,"relay":false,"IPv6":false}
           ]},
          {"name":"A Friend's Server","product":"Plex Media Server","clientIdentifier":"demo-machine-0002",
           "provides":"server,player","accessToken":"demo-shared-token-not-real","owned":false,
           "presence":false,"httpsRequired":true,"sourceTitle":"demo-friend",
           "connections":[
             {"protocol":"https","address":"203.0.113.20","port":32400,
              "uri":"https://203-0-113-20.demo2.plex.direct:32400","local":false,"relay":false,"IPv6":false}
           ]},
          {"name":"Demo’s iPhone","product":"Plex for iOS","clientIdentifier":"demo-phone-0001",
           "provides":"client,player","accessToken":null,"owned":true,"presence":true,"connections":[]},
          {"name":"Tokenless Server","product":"Plex Media Server","clientIdentifier":"demo-machine-0003",
           "provides":"server","owned":false,"presence":true,"connections":[]}
        ]
        """

    static let identity = #"{"MediaContainer":{"size":0,"machineIdentifier":"demo-machine-0001"}}"#
    static let otherIdentity =
        #"{"MediaContainer":{"size":0,"machineIdentifier":"someone-elses-server"}}"#

    static let sections = """
        {"MediaContainer":{"size":3,"Directory":[
          {"key":"3","type":"artist","title":"Records","updatedAt":1700000000,"scannedAt":1700000000},
          {"key":"1","type":"movie","title":"Films"},
          {"key":"7","type":"artist","title":"Tapes"}
        ]}}
        """

    static let maintenance = """
        {"Response":{"code":503,"title":"Maintenance","state":"databaseMigration","phase":"migrating"}}
        """

    static func server(httpsRequired: Bool = false) -> PlexServer {
        PlexServer(
            name: name,
            clientIdentifier: machineID,
            accessToken: PlexToken(serverToken),
            isOwned: true,
            isPresent: true,
            httpsRequired: httpsRequired,
            connections: [
                connection(relay, address: "198.51.100.7", port: 8443, relay: true),
                connection(remote, address: "203.0.113.10"),
                connection(local, address: "192.168.1.20", local: true),
            ]
        )
    }

    static func connection(
        _ uri: String, address: String, port: Int = 32400, scheme: String = "https",
        local: Bool = false, relay: Bool = false, ipv6: Bool = false
    ) -> PlexConnection {
        PlexConnection(
            scheme: scheme, address: address, port: port, uri: URL(string: uri)!,
            isLocal: local, isRelay: relay, isIPv6: ipv6
        )
    }

    /// A network where every connection of the demo server answers.
    static func network() -> FakePlexNetwork {
        let network = FakePlexNetwork()
        for base in [local, localHTTP, remote, relay] {
            network.route(base + "/identity", .json(200, identity))
            network.route(base + "/library/sections", .json(200, sections))
        }
        return network
    }

    static func connection(on network: FakePlexNetwork) -> PlexServerConnection {
        PlexServerConnection(server: server(), identity: Demo.identity, transport: network)
    }
}
