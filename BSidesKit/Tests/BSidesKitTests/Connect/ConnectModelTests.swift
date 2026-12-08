import BSidesDemo
import Foundation
import Testing

@testable import BSidesKit

/// #55: sign in, choose a server and its music libraries, load them, open the shelf; relaunch
/// from the cache; say problems in words with a retry; sign out leaving nothing behind; the demo.
@Suite("Connect flow")
@MainActor
struct ConnectModelTests {
    nonisolated static let pinsURL = "https://plex.tv/api/v2/pins"
    nonisolated static let pinURL = "https://plex.tv/api/v2/pins/4242"

    /// One test's world: fakes for plex.tv and the server, and a temporary cache folder.
    struct World {
        let network: FakePlexNetwork
        let credentials: InMemoryCredentialsStore
        let choices: InMemoryLibraryChoiceStore
        let cacheRoot: URL
        /// Stands for the cover cache, which sign-out removes too.
        var coverFolder: URL { cacheRoot.deletingLastPathComponent().appending(path: cacheRoot.lastPathComponent + "-covers") }
        var makeLibrary: @Sendable (PlexServerConnection) -> any PlexLibrary = { _ in
            DemoPlexLibrary()
        }

        init(signedIn: Bool = false) {
            network = DemoServer.network()
            network.route(DemoServer.resourcesURL, .json(200, DemoServer.resources))
            network.route(ConnectModelTests.pinsURL, .json(201, Demo.pin()))
            network.route(ConnectModelTests.pinURL, .json(200, Demo.pin(token: Demo.token)))
            credentials = InMemoryCredentialsStore(
                token: signedIn ? PlexToken(Demo.token) : nil, clientIdentifier: "demo-client-0001")
            choices = InMemoryLibraryChoiceStore()
            cacheRoot = FileManager.default.temporaryDirectory
                .appending(path: "connect-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
        }

        @MainActor
        func model() -> ConnectModel {
            ConnectModel(
                environment: .init(
                    credentials: credentials, choices: choices, transport: network,
                    cacheRoot: cacheRoot, signOutFolders: [coverFolder], makeLibrary: makeLibrary,
                    demoLibrary: { DemoPlexLibrary() }, pollInterval: .milliseconds(5),
                    probeTimeout: 0.5),
                device: .init(version: "1.0", kind: "iPhone", name: "Demo’s iPhone"))
        }

        /// Every connection of the demo server stops answering.
        func serverGoesOffline() {
            for base in [DemoServer.local, DemoServer.localHTTP, DemoServer.remote, DemoServer.relay] {
                network.route(base + "/identity", .offline)
                network.route(base + "/library/sections", .offline)
            }
        }

        func serverComesBack() {
            for base in [DemoServer.local, DemoServer.localHTTP, DemoServer.remote, DemoServer.relay] {
                network.route(base + "/identity", .json(200, DemoServer.identity))
                network.route(base + "/library/sections", .json(200, DemoServer.sections))
            }
        }
    }

    /// Waits for a condition that a background task makes true, for up to two seconds.
    func eventually(_ condition: () -> Bool) async throws {
        for _ in 0..<200 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("The condition never became true")
    }

    /// Signs in and opens the demo server's "Tapes" library, which `DemoPlexLibrary` serves.
    func signInAndOpenTapes(_ model: ConnectModel, library title: String = "Tapes") async throws {
        await model.signIn()
        guard case .choosingServer(let servers?) = model.phase else {
            Issue.record("Expected the server list, got \(model.phase)")
            return
        }
        let server = try #require(servers.first { $0.name == DemoServer.name })
        await model.choose(server)
        guard case .choosingLibrary(_, let sections?) = model.phase else {
            Issue.record("Expected the library list, got \(model.phase)")
            return
        }
        await model.open(sections.filter { $0.title == title }, on: server)
    }

    // MARK: Launch

    @Test("Launch goes to sign-in without a token, to the servers without a choice, else opens")
    func launchRoute() {
        let choice = PlexLibraryChoice(
            serverID: "demo-machine-0001", serverName: "Demo Server",
            sections: [.init(key: "7", title: "Tapes")])
        #expect(LaunchRoute(hasToken: false, choice: choice) == .signIn)
        #expect(LaunchRoute(hasToken: true, choice: nil) == .chooseServer)
        let empty = PlexLibraryChoice(serverID: "x", serverName: "X", sections: [])
        #expect(LaunchRoute(hasToken: true, choice: empty) == .chooseServer)
        #expect(LaunchRoute(hasToken: true, choice: choice) == .open(choice))
    }

    @Test("A new install starts signed out")
    func newInstall() async {
        let model = World().model()
        await model.start()
        #expect(model.phase == .signedOut)
    }

    // MARK: Sign in to the shelf

    @Test("Signing in lists the servers, then their music libraries, then opens the shelf")
    func signInToShelf() async throws {
        let world = World()
        let model = world.model()
        await model.start()
        try await signInAndOpenTapes(model)

        #expect(world.credentials.token() == PlexToken(Demo.token))
        guard case .ready(let loaded) = model.phase else {
            Issue.record("Expected the shelf, got \(model.phase)")
            return
        }
        #expect(loaded.title == "Tapes")
        #expect(loaded.serverName == DemoServer.name)
        #expect(loaded.albums.count == DemoPlexLibrary().allAlbums.count)
        #expect(!loaded.isDemo)
        #expect(world.choices.choice()?.sections.map(\.key) == ["7"])
        let cache = LibraryStore.directory(
            in: world.cacheRoot, server: DemoServer.machineID, section: "7")
        #expect(FileManager.default.fileExists(atPath: cache.appending(path: "library.json").path))
    }

    @Test("The sign-in sheet gets plex.tv's page while the PIN waits")
    func signInShowsAuthPage() async throws {
        let world = World()
        world.network.route(Self.pinURL, .json(200, Demo.pin()))
        let model = world.model()
        let signingIn = Task { await model.signIn() }
        try await eventually {
            if case .signingIn(let url?) = model.phase { return url.host == "app.plex.tv" }
            return false
        }
        // The user approves on plex.tv.
        world.network.route(Self.pinURL, .json(200, Demo.pin(token: Demo.token)))
        await signingIn.value
        #expect(model.phase == .choosingServer(servers: model.servers))
        #expect(model.servers?.count == 2)
    }

    @Test("Closing the sign-in sheet stops polling and returns to sign-in")
    func cancelSignIn() async throws {
        let world = World()
        world.network.route(Self.pinURL, .json(200, Demo.pin()))
        let model = world.model()
        let signingIn = Task { await model.signIn() }
        try await eventually {
            if case .signingIn(.some) = model.phase { return true }
            return false
        }
        model.cancelSignIn()
        await signingIn.value
        #expect(model.phase == .signedOut)
        #expect(world.credentials.token() == nil)
        let polls = world.network.requests.count
        try await Task.sleep(for: .milliseconds(50))
        #expect(world.network.requests.count == polls)
    }

    @Test("Each listed server says in words whether it answers")
    func serverStatuses() async throws {
        let world = World(signedIn: true)
        let model = world.model()
        await model.start()
        try await eventually {
            model.serverStatuses["demo-machine-0002"] == .offline
                && { if case .connected = model.serverStatuses[DemoServer.machineID] { true } else { false } }()
        }
    }

    // MARK: Relaunch

    @Test("Relaunching opens the shelf straight from the cache, even offline")
    func relaunchFromCache() async throws {
        let world = World()
        let first = world.model()
        await first.start()
        try await signInAndOpenTapes(first)

        // Offline from here on: plex.tv and the server.
        world.network.route(DemoServer.resourcesURL, .offline)
        world.serverGoesOffline()
        let relaunched = world.model()
        await relaunched.start()
        guard case .ready(let loaded) = relaunched.phase else {
            Issue.record("Expected the shelf from the cache, got \(relaunched.phase)")
            return
        }
        #expect(loaded.albums.count == DemoPlexLibrary().allAlbums.count)
        await relaunched.refresh()
        #expect(
            relaunched.refreshProblem?.message
                == "Can’t reach plex.tv right now. Check your connection and try again.")
        #expect(relaunched.refreshProblem?.recovery == .retry)
        // The shelf stays.
        #expect(relaunched.phase == .ready(loaded))
    }

    // MARK: Problems

    @Test("A sleeping server is said in words, and Retry tries again")
    func offlineServerRetry() async throws {
        let world = World(signedIn: true)
        world.serverGoesOffline()
        let model = world.model()
        await model.start()
        let server = try #require(model.servers?.first { $0.name == DemoServer.name })
        await model.choose(server)
        #expect(
            model.phase
                == .failed(
                    ConnectProblem(
                        message: "Can’t reach Demo Server. It may be asleep or offline.",
                        recovery: .retry)))

        world.serverComesBack()
        await model.recover()
        guard case .choosingLibrary(_, let sections?) = model.phase else {
            Issue.record("Expected the library list, got \(model.phase)")
            return
        }
        #expect(sections.map(\.title) == ["Records", "Tapes"])
    }

    @Test("The app reads a chosen server's music over HTTP")
    func serverLibraryByDefault() {
        let environment = ConnectModel.Environment(
            credentials: InMemoryCredentialsStore(), choices: InMemoryLibraryChoiceStore(),
            cacheRoot: nil, demoLibrary: { DemoPlexLibrary() })
        let library = environment.makeLibrary(DemoServer.connection(on: DemoServer.network()))
        #expect(library is PlexServerLibrary)
    }

    @Test("A library the server no longer has asks for another choice")
    func sectionGone() async throws {
        // The demo library serves only "Tapes", so "Records" answers 404 like a deleted section.
        let model = World().model()
        try await signInAndOpenTapes(model, library: "Records")
        guard case .failed(let problem) = model.phase else {
            Issue.record("Expected a problem, got \(model.phase)")
            return
        }
        #expect(problem.recovery == .chooseServer)
        #expect(problem.message == "Demo Server no longer has this library. Choose another one.")
    }

    @Test("Errors read as words a person understands")
    func problemWords() {
        #expect(
            ConnectProblem(URLError(.notConnectedToInternet)).message
                == "You’re offline. Check your connection and try again.")
        #expect(
            ConnectProblem(PlexError.serverStartingUp(retryAfter: 5), serverName: "Den").message
                == "Den is starting up. Try again in 5 seconds.")
        let signedOut = ConnectProblem(PlexError.unauthorized)
        #expect(signedOut.recovery == .signIn)
        #expect(signedOut.message == "plex.tv signed B-Sides out on this device. Sign in again.")
        let gone = ConnectProblem(ConnectError.serverGone(name: "Den"))
        #expect(gone.recovery == .chooseServer)
        #expect(gone.message == "Den is no longer on your Plex account. Choose another server.")
        // No problem's words carry a token.
        #expect(!ConnectProblem(PlexError.unexpectedStatus(500)).message.contains(Demo.token))
    }

    @Test("Loading says what it loads and how far it has got")
    func loadingWords() {
        let start = LoadingProgress(sectionTitle: "Tapes")
        #expect(start.message == "Opening Tapes…")
        #expect(start.fraction == nil)
        let albums = LoadingProgress(
            sectionTitle: "Tapes", sectionIndex: 1, sectionCount: 2,
            progress: LibraryProgress(phase: .albums, loaded: 50, total: 100))
        #expect(albums.message == "Loading albums… 50 of 100")
        #expect(albums.fraction == (1 + 0.1 + 0.45) / 2)
        let choice = PlexLibraryChoice(
            serverID: "x", serverName: "Den",
            sections: [.init(key: "1", title: "Records"), .init(key: "2", title: "Tapes"),
                       .init(key: "3", title: "Reels")])
        #expect(choice.title == "Records, Tapes & Reels")
    }

    // MARK: Sign out and the demo

    @Test("Signing out leaves no token, choice or cache behind")
    func signOut() async throws {
        let world = World()
        let model = world.model()
        await model.start()
        try await signInAndOpenTapes(model)
        #expect(FileManager.default.fileExists(atPath: world.cacheRoot.path))
        try FileManager.default.createDirectory(at: world.coverFolder, withIntermediateDirectories: true)

        await model.signOut()
        #expect(model.phase == .signedOut)
        #expect(world.credentials.token() == nil)
        #expect(world.choices.choice() == nil)
        #expect(!FileManager.default.fileExists(atPath: world.cacheRoot.path))
        #expect(!FileManager.default.fileExists(atPath: world.coverFolder.path))
        // The install keeps its identifier, so plex.tv doesn't list a second device.
        #expect(world.credentials.storedClientIdentifier() == "demo-client-0001")
    }

    @Test("Try the demo opens the made-up library with no account and no network")
    func demo() async throws {
        let world = World()
        let model = world.model()
        await model.start()
        await model.tryDemo()
        guard case .ready(let loaded) = model.phase else {
            Issue.record("Expected the demo shelf, got \(model.phase)")
            return
        }
        #expect(loaded.isDemo)
        #expect(loaded.albums.count == DemoPlexLibrary().allAlbums.count)
        #expect(world.network.requests.isEmpty)
        #expect(world.credentials.token() == nil)
        model.leaveDemo()
        #expect(model.phase == .signedOut)
    }

    @Test("Starting again, as a second Mac window does, keeps the open demo (#201)")
    func secondStartKeepsTheDemo() async throws {
        let world = World()
        let model = world.model()
        await model.start()
        await model.tryDemo()
        await model.start()
        guard case .ready(let loaded) = model.phase else {
            Issue.record("Expected the demo shelf, got \(model.phase)")
            return
        }
        #expect(loaded.isDemo)
    }

    @Test("Starting again keeps a signed-in library open without loading it again (#201)")
    func secondStartKeepsTheLibrary() async throws {
        let world = World()
        let model = world.model()
        await model.start()
        try await signInAndOpenTapes(model)
        let generation = model.libraryGeneration
        await model.start()
        guard case .ready(let loaded) = model.phase else {
            Issue.record("Expected the shelf, got \(model.phase)")
            return
        }
        #expect(!loaded.isDemo)
        #expect(model.libraryGeneration == generation)
    }

    @Test("Opening the demo while the saved library refreshes keeps the demo (#68)")
    func demoOutlastsRefresh() async throws {
        let world = World()
        let first = world.model()
        await first.start()
        try await signInAndOpenTapes(first)

        // The relaunch opens the saved library from the cache, and its refresh is still waiting
        // on plex.tv when the demo opens.
        world.network.route(
            DemoServer.resourcesURL, .slow(.milliseconds(300), .json(200, DemoServer.resources)))
        let relaunched = world.model()
        await relaunched.start()
        guard case .ready(let saved) = relaunched.phase, !saved.isDemo else {
            Issue.record("Expected the saved library, got \(relaunched.phase)")
            return
        }
        await relaunched.tryDemo()
        try await Task.sleep(for: .milliseconds(600))

        guard case .ready(let loaded) = relaunched.phase else {
            Issue.record("Expected the demo shelf, got \(relaunched.phase)")
            return
        }
        #expect(loaded.isDemo)
        #expect(!relaunched.isRefreshing)
        #expect(relaunched.refreshProblem == nil)
    }
}
