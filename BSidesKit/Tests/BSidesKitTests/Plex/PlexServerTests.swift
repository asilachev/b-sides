import Foundation
import Testing

@testable import BSidesKit

/// docs/plan.md → #6: the user's servers from plex.tv, the connection to each, its music sections,
/// the user's choice, and what an unreachable server says.
@Suite("Plex servers")
struct PlexServerTests {
    // MARK: Listing servers

    @Test("plex.tv's resources list gives the servers, with their own tokens and connections")
    func resourcesKeepServers() async throws {
        let network = FakePlexNetwork()
        network.route(DemoServer.resourcesURL, .json(200, DemoServer.resources))
        let servers = try await PlexServers(identity: Demo.identity, transport: network)
            .servers(token: PlexToken(Demo.token))

        #expect(servers.map(\.name) == ["Demo Server", "A Friend's Server"])
        let own = try #require(servers.first)
        #expect(own.clientIdentifier == "demo-machine-0001")
        #expect(own.accessToken == PlexToken(DemoServer.serverToken))
        #expect(own.isOwned && own.isPresent && !own.httpsRequired)
        #expect(own.connections.count == 3)
        let relay = own.connections[0]
        #expect(relay.scheme == "https" && relay.address == "198.51.100.7" && relay.port == 8443)
        #expect(relay.uri.absoluteString == DemoServer.relay)
        #expect(relay.isRelay && !relay.isLocal && !relay.isIPv6)
        #expect(own.connections[2].isLocal)

        let shared = servers[1]
        #expect(!shared.isOwned && !shared.isPresent && shared.httpsRequired)
        #expect(shared.ownerName == "demo-friend")
        #expect(shared.accessToken == PlexToken("demo-shared-token-not-real"))

        let request = try #require(network.requests.first)
        #expect(
            request.url?.absoluteString
                == "https://clients.plex.tv/api/v2/resources?includeHttps=1&includeRelay=1&includeIPv6=1"
        )
        #expect(request.value(forHTTPHeaderField: "X-Plex-Token") == Demo.token)
        #expect(request.value(forHTTPHeaderField: "Accept") == "application/json")
    }

    @Test("A 401 from plex.tv's resources list means the user has to sign in again")
    func resourcesUnauthorized() async {
        let network = FakePlexNetwork()
        network.route(DemoServer.resourcesURL, .json(401, #"{"errors":[{"code":1001}]}"#))
        await #expect(throws: PlexError.unauthorized) {
            try await PlexServers(identity: Demo.identity, transport: network)
                .servers(token: PlexToken(Demo.token))
        }
    }

    // MARK: Choosing a connection

    @Test("Connections are tried local before remote before relay, https before http, IPv4 first")
    func preferenceOrder() {
        let server = PlexServer(
            name: DemoServer.name, clientIdentifier: DemoServer.machineID,
            accessToken: PlexToken(DemoServer.serverToken), isOwned: true, isPresent: true,
            connections: [
                DemoServer.connection(DemoServer.relay, address: "198.51.100.7", relay: true),
                DemoServer.connection(
                    "http://203.0.113.10:32400", address: "203.0.113.10", scheme: "http"),
                DemoServer.connection(
                    "https://fd00--20.demo.plex.direct:32400", address: "fd00::20", local: true,
                    ipv6: true),
                DemoServer.connection(DemoServer.remote, address: "203.0.113.10"),
                DemoServer.connection(DemoServer.local, address: "192.168.1.20", local: true),
            ]
        )
        #expect(
            server.candidates.map(\.uri.absoluteString) == [
                DemoServer.local,
                "https://fd00--20.demo.plex.direct:32400",
                DemoServer.localHTTP,
                "http://[fd00::20]:32400",
                DemoServer.remote,
                "http://203.0.113.10:32400",
                DemoServer.relay,
            ])
    }

    @Test("A server that requires https is never tried over plain http")
    func httpsRequiredSkipsHTTP() {
        let uris = DemoServer.server(httpsRequired: true).candidates.map(\.uri.absoluteString)
        #expect(uris == [DemoServer.local, DemoServer.remote, DemoServer.relay])
    }

    @Test("The local connection wins when every connection answers, even when it answers last")
    func localWins() async {
        let network = DemoServer.network()
        network.route(
            DemoServer.local + "/identity", .slow(.milliseconds(150), .json(200, DemoServer.identity)))
        let connection = DemoServer.connection(on: network)

        let status = await connection.connect()

        let local = DemoServer.server().candidates[0]
        #expect(status == .connected(local))
        #expect(await connection.current == local)
        #expect(await connection.statusMessage == "Connected to Demo Server.")
        let probe = network.requests.first { $0.url?.absoluteString == DemoServer.local + "/identity" }
        #expect(probe?.value(forHTTPHeaderField: "X-Plex-Token") == DemoServer.serverToken)
        #expect(probe?.timeoutInterval == 5)
    }

    @Test("When the local connection stops answering, requests move to the remote one")
    func failoverWhenLocalDies() async throws {
        let network = DemoServer.network()
        let connection = DemoServer.connection(on: network)
        _ = try await connection.musicSections()
        #expect(await connection.current?.uri.absoluteString == DemoServer.local)

        network.route(DemoServer.local + "/identity", .offline)
        network.route(DemoServer.local + "/library/sections", .offline)
        network.route(DemoServer.localHTTP + "/identity", .offline)
        let sections = try await connection.musicSections()

        #expect(sections.map(\.title) == ["Records", "Tapes"])
        #expect(await connection.current?.uri.absoluteString == DemoServer.remote)
        #expect(
            network.requests.last?.url?.absoluteString == DemoServer.remote + "/library/sections")
    }

    @Test("The relay is used only when nothing else answers, and the status says so")
    func relayIsLastResort() async {
        let network = DemoServer.network()
        for base in [DemoServer.local, DemoServer.localHTTP, DemoServer.remote] {
            network.route(base + "/identity", .offline)
        }
        let connection = DemoServer.connection(on: network)

        let status = await connection.connect()

        #expect(status == .connected(DemoServer.server().candidates.last!))
        #expect(
            await connection.statusMessage
                == "Connected to Demo Server through Plex’s relay, so music may take longer to start."
        )
    }

    @Test("An address that answers as a different server is skipped")
    func otherServerSkipped() async {
        let network = DemoServer.network()
        network.route(DemoServer.local + "/identity", .json(200, DemoServer.otherIdentity))
        network.route(DemoServer.localHTTP + "/identity", .json(200, DemoServer.otherIdentity))
        let connection = DemoServer.connection(on: network)
        await connection.connect()
        #expect(await connection.current?.uri.absoluteString == DemoServer.remote)
    }

    @Test("Requests that fail together share one reconnect")
    func concurrentReconnectsShareProbing() async throws {
        let network = DemoServer.network()
        let connection = DemoServer.connection(on: network)
        await connection.connect()
        network.route(DemoServer.local + "/identity", .offline)
        network.route(DemoServer.local + "/library/sections", .offline)
        network.route(DemoServer.localHTTP + "/identity", .offline)

        async let first = connection.musicSections()
        async let second = connection.musicSections()
        _ = try await (first, second)

        let remoteProbes = network.requests.filter {
            $0.url?.absoluteString == DemoServer.remote + "/identity"
        }
        #expect(remoteProbes.count <= 2, "one probe at connect, at most one more at reconnect")
    }

    // MARK: Music sections

    @Test("Only music sections are listed, asked for as JSON with the server's token")
    func musicSectionsOnly() async throws {
        let network = DemoServer.network()
        let sections = try await DemoServer.connection(on: network).musicSections()

        #expect(sections.map(\.key) == ["3", "7"])
        #expect(sections.allSatisfy { $0.isMusic })
        let request = try #require(
            network.requests.first { $0.url?.path() == "/library/sections" })
        #expect(request.url?.absoluteString == DemoServer.local + "/library/sections")
        #expect(request.value(forHTTPHeaderField: "X-Plex-Token") == DemoServer.serverToken)
        #expect(request.value(forHTTPHeaderField: "Accept") == "application/json")
    }

    // MARK: Unreachable servers

    @Test("A server that doesn't answer says so in words")
    func offlineInWords() async {
        let connection = DemoServer.connection(on: FakePlexNetwork())
        #expect(await connection.connect() == .offline)
        #expect(
            await connection.statusMessage == "Can’t reach Demo Server. It may be asleep or offline.")
        await #expect(throws: PlexError.serverUnreachable) {
            try await connection.musicSections()
        }
    }

    @Test("Every status has words for the user")
    func statusWording() {
        let local = DemoServer.server().candidates[0]
        let cases: [(PlexServerStatus, String)] = [
            (.connecting, "Looking for Demo Server…"),
            (.connected(local), "Connected to Demo Server."),
            (.startingUp(retryAfter: 30), "Demo Server is starting up. Try again in 30 seconds."),
            (.startingUp(retryAfter: 1), "Demo Server is starting up. Try again in 1 second."),
            (.startingUp(retryAfter: nil), "Demo Server is starting up. Try again in a moment."),
            (.offline, "Can’t reach Demo Server. It may be asleep or offline."),
            (
                .unauthorized,
                "Demo Server didn’t accept your Plex account. Sign in again, or ask its owner to share it again."
            ),
        ]
        for (status, words) in cases {
            #expect(status.message(serverName: DemoServer.name) == words)
        }
    }

    @Test("A server answering 503 while it starts up reads as starting up, then recovers")
    func startingUp() async throws {
        let network = DemoServer.network()
        let maintenance = FakePlexNetwork.Answer.json(
            503, DemoServer.maintenance, headers: ["Retry-After": "30"])
        for base in [DemoServer.local, DemoServer.localHTTP, DemoServer.remote, DemoServer.relay] {
            network.route(base + "/identity", maintenance)
            network.route(base + "/library/sections", maintenance)
        }
        let connection = DemoServer.connection(on: network)

        #expect(await connection.connect() == .startingUp(retryAfter: 30))
        #expect(await connection.current?.uri.absoluteString == DemoServer.local)
        await #expect(throws: PlexError.serverStartingUp(retryAfter: 30)) {
            try await connection.musicSections()
        }
        #expect(
            await connection.statusMessage
                == "Demo Server is starting up. Try again in 30 seconds.")

        network.route(DemoServer.local + "/library/sections", .json(200, DemoServer.sections))
        #expect(try await connection.musicSections().count == 2)
        #expect(await connection.status == .connected(DemoServer.server().candidates[0]))
    }

    @Test("A server that refuses its token everywhere reads as unauthorized")
    func unauthorized() async {
        let network = FakePlexNetwork()
        for base in [DemoServer.local, DemoServer.localHTTP, DemoServer.remote, DemoServer.relay] {
            network.route(base + "/identity", .json(401, "{}"))
        }
        let connection = DemoServer.connection(on: network)
        #expect(await connection.connect() == .unauthorized)
        await #expect(throws: PlexError.unauthorized) { try await connection.musicSections() }
    }

    // MARK: The token

    @Test("Tokens never show in URLs, errors or descriptions")
    func tokensStayHidden() async throws {
        let network = DemoServer.network()
        network.route(DemoServer.resourcesURL, .json(200, DemoServer.resources))
        let servers = try await PlexServers(identity: Demo.identity, transport: network)
            .servers(token: PlexToken(Demo.token))
        let connection = DemoServer.connection(on: network)
        _ = try await connection.musicSections()
        let status = await connection.status

        var dumped = ""
        dump(servers, to: &dumped)
        let errors: [PlexError] = [
            .unauthorized, .serverUnreachable, .serverStartingUp(retryAfter: 30),
            .serverStartingUp(retryAfter: nil),
        ]
        let texts =
            network.requests.compactMap(\.url?.absoluteString)
            + servers.map { "\($0)" } + [dumped, "\(status)", String(reflecting: status)]
            + errors.map { "\($0)" }
        let secrets = [Demo.token, DemoServer.serverToken, "demo-shared-token-not-real"]
        for text in texts {
            for secret in secrets {
                #expect(!text.contains(secret), "\(text)")
            }
        }
    }
}

/// docs/plan.md → #6: the user's pick survives relaunches, and holds no token.
@Suite("Library choice")
struct PlexLibraryChoiceTests {
    static let choice = PlexLibraryChoice(
        serverID: DemoServer.machineID,
        serverName: DemoServer.name,
        sections: [.init(key: "3", title: "Records"), .init(key: "7", title: "Tapes")]
    )

    @Test("The choice survives a relaunch through UserDefaults, and holds no token")
    func roundTrip() throws {
        let suite = "com.silachev.bsides.tests.choice.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        #expect(try UserDefaultsLibraryChoiceStore(defaults: defaults).choice() == nil)
        try UserDefaultsLibraryChoiceStore(defaults: defaults).setChoice(Self.choice)
        // A new store over the same defaults stands in for the next launch.
        #expect(try UserDefaultsLibraryChoiceStore(defaults: defaults).choice() == Self.choice)

        let saved = try #require(defaults.data(forKey: UserDefaultsLibraryChoiceStore.key))
        let text = String(decoding: saved, as: UTF8.self)
        #expect(!text.contains(DemoServer.serverToken) && !text.contains(Demo.token))

        UserDefaultsLibraryChoiceStore(defaults: defaults).removeChoice()
        #expect(try UserDefaultsLibraryChoiceStore(defaults: defaults).choice() == nil)
    }

    @Test("A choice saved by this version keeps loading")
    func savedChoiceLoads() throws {
        let saved = """
            {"serverID":"demo-machine-0001","serverName":"Demo Server",\
            "sections":[{"key":"3","title":"Records"},{"key":"7","title":"Tapes"}]}
            """
        let choice = try JSONDecoder().decode(PlexLibraryChoice.self, from: Data(saved.utf8))
        #expect(choice == Self.choice)
    }

    @Test("The choice is made from a server and its sections, and finds the server again")
    func choiceFromServer() async throws {
        let sections = try await DemoServer.connection(on: DemoServer.network()).musicSections()
        let server = DemoServer.server()
        let choice = PlexLibraryChoice(server: server, sections: sections)
        #expect(choice == Self.choice)
        #expect(choice.server(in: [server]) == server)
        #expect(choice.server(in: []) == nil)
    }
}
