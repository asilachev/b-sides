import Foundation
import Observation

/// The flow from launch to the shelf (#55): sign in with plex.tv, choose a server and its music
/// libraries, load them into the cache, and open the shelf; or open the made-up demo library with
/// no account. At launch it restores what the device kept, so a relaunch opens the shelf straight
/// from the cache and refreshes it behind.
///
/// It has no UI: the app's screens show `phase` and call the actions, and the app opens the
/// sign-in page in the system's web authentication sheet. The token stays in the
/// `CredentialsStore` (the Keychain on the iPhone, a file on the Mac, #103) and is read from there
/// each time it's needed; this model never holds it (AGENTS.md → Ground rules).
@MainActor
@Observable
public final class ConnectModel {
    /// Who the app says it is to plex.tv, from UIKit or AppKit.
    public struct Device: Hashable, Sendable {
        public var version: String
        /// `iPhone`, `iPad` or `Mac`.
        public var kind: String
        public var name: String

        public init(version: String, kind: String, name: String) {
            self.version = version
            self.kind = kind
            self.name = name
        }
    }

    /// What the model talks to and keeps things in. Tests pass fakes and a temporary folder.
    public struct Environment: Sendable {
        public var credentials: any CredentialsStore
        public var choices: any LibraryChoiceStore
        public var transport: any HTTPTransport
        /// The folder the library caches live in (`LibraryStore.defaultRoot()` in the app); `nil`
        /// keeps them in memory.
        public var cacheRoot: URL?
        /// Other folders of the user's data that sign-out removes, such as the cover cache.
        public var signOutFolders: [URL]
        /// Makes the `PlexLibrary` for a connected server: `PlexServerLibrary`, over HTTP (#47);
        /// tests serve the demo library instead.
        public var makeLibrary: @Sendable (PlexServerConnection) -> any PlexLibrary
        /// The made-up library behind "Try the demo" (`DemoPlexLibrary`, which BSidesKit can't
        /// import).
        public var demoLibrary: @Sendable () -> any PlexLibrary
        /// How often sign-in asks plex.tv about the PIN.
        public var pollInterval: Duration
        /// How long a server's connection gets to answer.
        public var probeTimeout: TimeInterval

        public init(
            credentials: any CredentialsStore,
            choices: any LibraryChoiceStore,
            transport: any HTTPTransport = URLSessionTransport(),
            cacheRoot: URL?,
            signOutFolders: [URL] = [],
            makeLibrary: @escaping @Sendable (PlexServerConnection) -> any PlexLibrary = {
                PlexServerLibrary(connection: $0)
            },
            demoLibrary: @escaping @Sendable () -> any PlexLibrary,
            pollInterval: Duration = .seconds(1),
            probeTimeout: TimeInterval = 5
        ) {
            self.credentials = credentials
            self.choices = choices
            self.transport = transport
            self.cacheRoot = cacheRoot
            self.signOutFolders = signOutFolders
            self.makeLibrary = makeLibrary
            self.demoLibrary = demoLibrary
            self.pollInterval = pollInterval
            self.probeTimeout = probeTimeout
        }
    }

    // MARK: State

    public private(set) var phase: ConnectPhase = .starting
    /// Each listed server's status, by its id, filled in as the servers answer.
    public private(set) var serverStatuses: [String: PlexServerStatus] = [:]
    /// The servers plex.tv listed last.
    public private(set) var servers: [PlexServer]?
    /// The saved choice, once there is one.
    public private(set) var choice: PlexLibraryChoice?
    /// A refresh behind a shelf opened from the cache is running.
    public private(set) var isRefreshing = false
    /// Why the last refresh behind the shelf failed, such as a sleeping server. The shelf still
    /// shows the cached library.
    public private(set) var refreshProblem: ConnectProblem?
    /// The library the shelf reads covers and tracks from; `nil` until the server is reached.
    public private(set) var library: (any PlexLibrary)? {
        didSet { libraryGeneration += 1 }
    }
    /// Counts changes of `library`, so the shelf knows when to make a new cover store.
    public private(set) var libraryGeneration = 0
    /// The connection `library` reads from, so a refresh on the same one keeps it.
    @ObservationIgnored private var libraryConnection: PlexServerConnection?

    private let environment: Environment
    private let device: Device
    private let account: PlexAccount

    @ObservationIgnored private var connections: [String: PlexServerConnection] = [:]
    /// Open caches, by server and section, so a refresh reuses the store the shelf opened.
    @ObservationIgnored private var stores: [String: LibraryStore] = [:]
    /// The demo's cache, in memory, while the demo is open.
    @ObservationIgnored private var demoStore: LibraryStore?
    /// The step the user is waiting on; a new one cancels it.
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var refreshing: Task<Void, Never>?
    /// The caches the shelf shows, with their sections, for details (#126).
    @ObservationIgnored private var shownStores: [(section: String, store: LibraryStore)] = []
    /// Fetches the details of what has none behind the shelf (#126).
    @ObservationIgnored private var filling: Task<Void, Never>?
    @ObservationIgnored private var probes: [Task<Void, Never>] = []
    /// The step that failed last, for Retry.
    @ObservationIgnored private var retryStep: (@MainActor () async -> Void)?
    @ObservationIgnored private var isSignOutWired = false

    public init(environment: Environment, device: Device) {
        self.environment = environment
        self.device = device
        account = PlexAccount(store: environment.credentials, transport: environment.transport)
    }

    // MARK: Actions

    /// Restores the last session: sign-in for a new install, the server list when no library was
    /// chosen, else the chosen library, from the cache when it has albums.
    public func start() async {
        await wireSignOut()
        await perform { await self.launch() }
    }

    /// Signs in with plex.tv's PIN flow. `phase` turns to `.signingIn(authURL:)` with the page to
    /// show; when the user approves there, it moves on to the server list.
    public func signIn() async {
        await perform { await self.signInStep() }
    }

    /// Stops waiting for plex.tv, such as when the user closed the sign-in sheet.
    public func cancelSignIn() {
        guard case .signingIn = phase else { return }
        work?.cancel()
        phase = .signedOut
    }

    /// Opens a server's music libraries.
    public func choose(_ server: PlexServer) async {
        await perform { await self.libraryListStep(server) }
    }

    /// Back from a server's libraries to the server list.
    public func backToServers() async {
        if let servers {
            work?.cancel()
            phase = .choosingServer(servers: servers)
        } else {
            await perform { await self.serverListStep() }
        }
    }

    /// Saves `sections` of `server` as the choice and loads them.
    public func open(_ sections: [PlexSection], on server: PlexServer) async {
        guard !sections.isEmpty else { return }
        await perform {
            let choice = PlexLibraryChoice(server: server, sections: sections)
            do {
                try self.environment.choices.setChoice(choice)
            } catch {
                self.fail(error)
                return
            }
            self.choice = choice
            await self.loadStep(choice, on: server)
        }
    }

    /// Opens the made-up demo library, with no account.
    public func tryDemo() async {
        await perform { await self.demoStep() }
    }

    /// Leaves the demo for the sign-in screen.
    public func leaveDemo() {
        work?.cancel()
        filling?.cancel()
        shownStores = []
        library = nil
        libraryConnection = nil
        phase = .signedOut
    }

    /// Back to the server list, to choose another library. The chosen library's cache stays
    /// until sign-out.
    public func chooseAnotherLibrary() async {
        refreshing?.cancel()
        filling?.cancel()
        refreshProblem = nil
        await perform { await self.serverListStep() }
    }

    /// Runs the step that failed again.
    public func retry() async {
        guard let retryStep else { return }
        await perform(retryStep)
    }

    /// Does what the failure's button offers (`ConnectProblem.Recovery`).
    public func recover() async {
        guard case .failed(let problem) = phase else { return }
        await recover(problem.recovery, retry: { await self.retry() })
    }

    /// Refreshes the shelf's library from the server, behind the shelf.
    public func refresh() async {
        guard case .ready(let loaded) = phase, !loaded.isDemo, let choice else { return }
        startRefresh(choice)
        await refreshing?.value
    }

    /// Does what the refresh problem's button offers.
    public func recoverRefresh() async {
        guard let refreshProblem else { return }
        await recover(refreshProblem.recovery, retry: { await self.refresh() })
    }

    /// An artist's or an album's details (#126): the summary, every tag and similar artists.
    /// Cached ones while the item is unchanged; else fetched from the server and cached; when the
    /// server can't be reached (or isn't yet), whatever the cache has, current or not, so they
    /// show offline. `nil` when nothing is known.
    public func details(for id: String) async -> LibraryDetails? {
        for (section, store) in shownStores {
            let snapshot = await store.snapshot
            guard snapshot.artists[id] != nil || snapshot.albums[id] != nil else { continue }
            if let library {
                let sync = LibrarySync(library: library, section: section, store: store)
                if let details = try? await sync.details(of: id) { return details }
            }
            return await store.cachedDetails(id)
        }
        return nil
    }

    /// The details the cache has, current or not, without asking the server (#126).
    public func cachedDetails(for id: String) async -> LibraryDetails? {
        for (_, store) in shownStores {
            if let details = await store.cachedDetails(id) { return details }
        }
        return nil
    }

    /// The tracks the library cache holds for the shelf's albums, by album rating key, read
    /// without the network, for smart playlists' rules on tracks (#127). The demo keeps no track
    /// cache, so it has none; its tracks list instantly instead.
    public func cachedTracksByAlbum() async -> [String: [Track]] {
        guard case .ready(let loaded) = phase, !loaded.isDemo, let choice else { return [:] }
        var tracks: [String: [Track]] = [:]
        for section in choice.sections {
            guard let store = stores[choice.serverID + "/" + section.key] else { continue }
            tracks.merge(await store.allCachedTracks()) { first, _ in first }
        }
        return tracks
    }

    /// Forgets the token, the saved choice and every cached library, and returns to sign-in
    /// (#55: "Sign out … leaves no token, choice or cache behind").
    public func signOut() async {
        work?.cancel()
        refreshing?.cancel()
        filling?.cancel()
        shownStores = []
        for probe in probes { probe.cancel() }
        probes = []
        for store in stores.values {
            try? await store.removeAll()
        }
        stores = [:]
        demoStore = nil
        connections = [:]
        servers = nil
        serverStatuses = [:]
        library = nil
        libraryConnection = nil
        choice = nil
        refreshProblem = nil
        retryStep = nil
        await wireSignOut()
        do {
            // The handler from `wireSignOut()` removes the saved choice and every cache.
            try await account.signOut()
            phase = .signedOut
        } catch {
            fail(error)
        }
    }

    // MARK: Album tracks

    /// The tracks the library cache holds for an album on the shelf, even ones fetched before
    /// the album last changed; `nil` when none are cached. It never asks the server, so the Mac
    /// inspector shows them straight away, then asks `tracks(album:)` (#69).
    public func cachedTracks(album id: String) async -> [Track]? {
        guard let store = await store(holding: id) else { return nil }
        return await store.cachedTracks(album: id, allowStale: true)
    }

    /// An album's tracks: from the cache while the album is unchanged, else from the server,
    /// which the cache then keeps. When the server can't be reached, or hasn't been yet, the
    /// cached tracks come back marked offline (#69).
    ///
    /// - Throws: the server's error, or `PlexError.serverUnreachable` before it was reached, when
    ///   the cache has no tracks for the album.
    public func tracks(album id: String) async throws -> AlbumTracks {
        let store = await store(holding: id)
        guard let library else {
            if let store, let cached = await store.cachedTracks(album: id, allowStale: true) {
                return AlbumTracks(tracks: cached, isOffline: true)
            }
            throw PlexError.serverUnreachable
        }
        guard let store else {
            return AlbumTracks(tracks: try await library.tracks(album: id).map(Track.init), isOffline: false)
        }
        if let current = await store.cachedTracks(album: id) {
            return AlbumTracks(tracks: current, isOffline: false)
        }
        do {
            let tracks = try await library.tracks(album: id).map(Track.init)
            try? await store.storeTracks(tracks, album: id)
            return AlbumTracks(tracks: tracks, isOffline: false)
        } catch {
            if let stale = await store.cachedTracks(album: id, allowStale: true) {
                return AlbumTracks(tracks: stale, isOffline: true)
            }
            throw error
        }
    }

    /// The open cache that has the album: the demo's while the demo shows, else the saved
    /// library's.
    private func store(holding album: String) async -> LibraryStore? {
        var candidates: [LibraryStore] = []
        if case .ready(let loaded) = phase, loaded.isDemo {
            candidates = demoStore.map { [$0] } ?? []
        } else if let choice {
            candidates = choice.sections.compactMap { stores[choice.serverID + "/" + $0.key] }
        }
        for store in candidates where await store.snapshot.albums[album] != nil {
            return store
        }
        return nil
    }

    // MARK: Steps

    private func launch() async {
        retryStep = { await self.launch() }
        let token: PlexToken?
        let saved: PlexLibraryChoice?
        do {
            token = try await account.token()
            // A choice that doesn't decode counts as none: the user picks again.
            saved = try? environment.choices.choice()
        } catch {
            fail(error)
            return
        }
        switch LaunchRoute(hasToken: token != nil, choice: saved) {
        case .signIn:
            phase = .signedOut
        case .chooseServer:
            await serverListStep()
        case .open(let choice):
            self.choice = choice
            await openFromCache(choice)
        }
    }

    private func signInStep() async {
        retryStep = { await self.signInStep() }
        phase = .signingIn(authURL: nil)
        do {
            let signIn = PlexSignIn(
                identity: try await identity(), transport: environment.transport,
                pollInterval: environment.pollInterval)
            let pin = try await signIn.createPIN()
            try Task.checkCancellation()
            phase = .signingIn(authURL: signIn.authURL(for: pin))
            let token = try await signIn.waitForApproval(of: pin)
            try Task.checkCancellation()
            try await account.signIn(with: token)
        } catch {
            fail(error)
            return
        }
        await serverListStep()
    }

    private func serverListStep() async {
        retryStep = { await self.serverListStep() }
        phase = .choosingServer(servers: nil)
        do {
            let token = try await requireToken()
            let identity = try await identity()
            let servers = try await PlexServers(
                identity: identity, transport: environment.transport
            ).servers(token: token)
            try Task.checkCancellation()
            self.servers = servers
            phase = .choosingServer(servers: servers)
            probe(servers, identity: identity)
        } catch {
            fail(error)
        }
    }

    private func libraryListStep(_ server: PlexServer) async {
        retryStep = { await self.libraryListStep(server) }
        phase = .choosingLibrary(server: server, sections: nil)
        do {
            let connection = connection(to: server, identity: try await identity())
            do {
                let sections = try await connection.musicSections()
                serverStatuses[server.id] = await connection.status
                try Task.checkCancellation()
                phase = .choosingLibrary(server: server, sections: sections)
            } catch {
                serverStatuses[server.id] = await connection.status
                throw error
            }
        } catch {
            fail(error, serverName: server.name)
        }
    }

    /// The cached library straight away when there is one, refreshed behind; else a full load.
    private func openFromCache(_ choice: PlexLibraryChoice) async {
        retryStep = { await self.openFromCache(choice) }
        do {
            let stores = try openStores(choice)
            let cached = await loaded(choice, stores)
            if !cached.albums.isEmpty {
                phase = .ready(cached)
                startRefresh(choice)
                return
            }
        } catch {
            fail(error, serverName: choice.serverName)
            return
        }
        phase = .loading(LoadingProgress(
            sectionTitle: choice.sections.first?.title, sectionCount: choice.sections.count))
        do {
            let server = try await findServer(choice)
            await loadStep(choice, on: server)
        } catch {
            // plex.tv's list failed, not the server.
            fail(error)
        }
    }

    private func loadStep(_ choice: PlexLibraryChoice, on server: PlexServer) async {
        retryStep = { await self.loadStep(choice, on: server) }
        phase = .loading(LoadingProgress(
            sectionTitle: choice.sections.first?.title, sectionCount: choice.sections.count))
        do {
            let connection = connection(to: server, identity: try await identity())
            let library = use(connection)
            let stores = try openStores(choice)
            try await sync(stores, of: choice, from: library, showingProgress: true)
            try Task.checkCancellation()
            phase = .ready(await loaded(choice, stores))
            refreshProblem = nil
            startDetailsFill(from: library)
        } catch {
            fail(error, serverName: server.name)
        }
    }

    private func demoStep() async {
        retryStep = { await self.demoStep() }
        // The saved library's refresh must not land on top of the demo, nor point the player and
        // covers at the real server behind it (#68).
        refreshing?.cancel()
        refreshing = nil
        filling?.cancel()
        refreshProblem = nil
        phase = .loading(LoadingProgress(sectionTitle: "the demo library"))
        let library = environment.demoLibrary()
        do {
            let sections = try await library.sections().filter(\.isMusic)
            let store = LibraryStore()
            for (index, section) in sections.enumerated() {
                let sync = LibrarySync(library: library, section: section.key, store: store)
                try await sync.sync(progress: progressHandler(index: index, of: sections.count, title: section.title))
            }
            try Task.checkCancellation()
            self.library = library
            demoStore = store
            libraryConnection = nil
            phase = .ready(
                LoadedLibrary.merging(
                    [await store.snapshot], title: "Demo Library", serverName: nil, isDemo: true))
            shownStores = sections.prefix(1).map { (section: $0.key, store: store) }
            startDetailsFill(from: library)
        } catch {
            fail(error)
        }
    }

    private func refreshStep(_ choice: PlexLibraryChoice) async {
        isRefreshing = true
        refreshProblem = nil
        defer { isRefreshing = false }
        let server: PlexServer
        do {
            server = try await findServer(choice)
        } catch {
            // plex.tv's list failed, not the server.
            guard !Task.isCancelled else { return }
            refreshProblem = ConnectProblem(error)
            return
        }
        do {
            // Only a shelf showing this saved library takes the refresh: never the demo (#68).
            guard !Task.isCancelled, showsSavedLibrary else { return }
            let connection = connection(to: server, identity: try await identity())
            let library = use(connection)
            let stores = try openStores(choice)
            try await sync(stores, of: choice, from: library, showingProgress: false)
            try Task.checkCancellation()
            guard showsSavedLibrary else { return }
            phase = .ready(await loaded(choice, stores))
            startDetailsFill(from: library)
        } catch {
            guard !Task.isCancelled else { return }
            refreshProblem = ConnectProblem(error, serverName: choice.serverName)
        }
    }

    // MARK: Helpers

    /// Runs `step` as the step the user waits on, cancelling the one before.
    private func perform(_ step: @escaping @MainActor () async -> Void) async {
        work?.cancel()
        let task = Task { await step() }
        work = task
        await task.value
    }

    private func recover(
        _ recovery: ConnectProblem.Recovery, retry: @MainActor () async -> Void
    ) async {
        switch recovery {
        case .retry: await retry()
        case .signIn: await signOut()
        case .chooseServer: await chooseAnotherLibrary()
        }
    }

    /// Shows `error` in words, unless the step was cancelled: then nobody is waiting for it.
    private func fail(_ error: any Error, serverName: String? = nil) {
        guard !Task.isCancelled, !(error is CancellationError) else { return }
        phase = .failed(ConnectProblem(error, serverName: serverName))
    }

    /// Whether the shelf shows a saved library, not the demo or another screen.
    private var showsSavedLibrary: Bool {
        guard case .ready(let loaded) = phase else { return false }
        return !loaded.isDemo
    }

    private func startRefresh(_ choice: PlexLibraryChoice) {
        refreshing?.cancel()
        refreshing = Task { await self.refreshStep(choice) }
    }

    /// Sign-out removes the saved choice and every cache on disk (`PlexAccount.onSignOut`).
    private func wireSignOut() async {
        guard !isSignOutWired else { return }
        isSignOutWired = true
        let choices = environment.choices
        let root = environment.cacheRoot
        let folders = environment.signOutFolders
        await account.onSignOut {
            try? choices.removeChoice()
            if let root { try? LibraryStore.removeEveryCache(root: root) }
            for folder in folders where FileManager.default.fileExists(atPath: folder.path) {
                try? FileManager.default.removeItem(at: folder)
            }
        }
    }

    private func identity() async throws -> PlexClientIdentity {
        try await account.identity(
            version: device.version, device: device.kind, deviceName: device.name)
    }

    private func requireToken() async throws -> PlexToken {
        guard let token = try await account.token() else { throw ConnectError.notSignedIn }
        return token
    }

    /// The chosen server in a fresh list from plex.tv, which carries its current token and
    /// addresses.
    private func findServer(_ choice: PlexLibraryChoice) async throws -> PlexServer {
        let servers = try await PlexServers(
            identity: try await identity(), transport: environment.transport
        ).servers(token: try await requireToken())
        self.servers = servers
        guard let server = choice.server(in: servers) else {
            throw ConnectError.serverGone(name: choice.serverName)
        }
        return server
    }

    /// The library on `connection`, kept while the connection is the same, so the shelf's covers
    /// survive a refresh.
    private func use(_ connection: PlexServerConnection) -> any PlexLibrary {
        if let library, libraryConnection === connection { return library }
        let library = environment.makeLibrary(connection)
        self.library = library
        libraryConnection = connection
        return library
    }

    /// One connection per server, kept while its details are unchanged.
    private func connection(
        to server: PlexServer, identity: PlexClientIdentity
    ) -> PlexServerConnection {
        if let existing = connections[server.id], existing.server == server { return existing }
        let connection = PlexServerConnection(
            server: server, identity: identity, transport: environment.transport,
            probeTimeout: environment.probeTimeout)
        connections[server.id] = connection
        return connection
    }

    /// Tries every listed server at once, so each row can say whether it answers.
    private func probe(_ servers: [PlexServer], identity: PlexClientIdentity) {
        for probe in probes { probe.cancel() }
        probes = servers.map { server in
            let connection = connection(to: server, identity: identity)
            serverStatuses[server.id] = .connecting
            return Task {
                let status = await connection.connect()
                guard !Task.isCancelled else { return }
                self.serverStatuses[server.id] = status
            }
        }
    }

    private func openStores(_ choice: PlexLibraryChoice) throws -> [LibraryStore] {
        try choice.sections.map { section in
            let key = choice.serverID + "/" + section.key
            if let store = stores[key] { return store }
            let store =
                if let root = environment.cacheRoot {
                    try LibraryStore(
                        directory: LibraryStore.directory(
                            in: root, server: choice.serverID, section: section.key))
                } else {
                    LibraryStore()
                }
            stores[key] = store
            return store
        }
    }

    private func sync(
        _ stores: [LibraryStore], of choice: PlexLibraryChoice, from library: any PlexLibrary,
        showingProgress: Bool
    ) async throws {
        for (index, (section, store)) in zip(choice.sections, stores).enumerated() {
            let sync = LibrarySync(library: library, section: section.key, store: store)
            try await sync.sync(
                progress: showingProgress
                    ? progressHandler(index: index, of: stores.count, title: section.title) : nil)
        }
    }

    private func progressHandler(
        index: Int, of count: Int, title: String
    ) -> LibrarySync.ProgressHandler {
        { [weak self] progress in
            Task { @MainActor in
                self?.progressed(
                    LoadingProgress(
                        sectionTitle: title, sectionIndex: index, sectionCount: count,
                        progress: progress))
            }
        }
    }

    /// Shows progress while loading; a late report from an earlier library is dropped.
    private func progressed(_ progress: LoadingProgress) {
        guard case .loading(let current) = phase, progress.sectionIndex >= current.sectionIndex
        else { return }
        phase = .loading(progress)
    }

    /// Fetches, behind the shelf, the details of every artist and album the shown caches have
    /// none or stale ones for (#126), then, if they changed any tags, shows the library again
    /// with them, for grouping by mood and collection. Details that only confirm what the lists
    /// sent change nothing on screen, so playback, which follows the phase, isn't disturbed. A
    /// failure leaves it for the next load or refresh.
    private func startDetailsFill(from library: any PlexLibrary) {
        filling?.cancel()
        let targets = shownStores
        filling = Task { [weak self] in
            var retagged = 0
            for (section, store) in targets {
                let sync = LibrarySync(library: library, section: section, store: store)
                guard let fill = try? await sync.fillDetails() else { break }
                retagged += fill.retagged
            }
            guard retagged > 0, !Task.isCancelled, let self else { return }
            await self.showFilledDetails(targets)
        }
    }

    /// The shelf's library again, from the same caches, once their details arrived.
    private func showFilledDetails(_ targets: [(section: String, store: LibraryStore)]) async {
        guard case .ready(let current) = phase,
            targets.map({ ObjectIdentifier($0.store) }) == shownStores.map({ ObjectIdentifier($0.store) })
        else { return }
        var snapshots: [LibrarySnapshot] = []
        for (_, store) in targets { snapshots.append(await store.snapshot) }
        guard case .ready(let still) = phase, still == current else { return }
        phase = .ready(
            LoadedLibrary.merging(
                snapshots, title: current.title, serverName: current.serverName, isDemo: current.isDemo))
    }

    private func loaded(_ choice: PlexLibraryChoice, _ stores: [LibraryStore]) async -> LoadedLibrary {
        shownStores = zip(choice.sections, stores).map { (section: $0.key, store: $1) }
        var snapshots: [LibrarySnapshot] = []
        for store in stores { snapshots.append(await store.snapshot) }
        return LoadedLibrary.merging(
            snapshots, title: choice.title, serverName: choice.serverName, isDemo: false)
    }
}
