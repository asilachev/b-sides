import BSidesDemo
import Foundation
import Synchronization
import Testing

@testable import BSidesKit

/// #43 and #58: the app's one player, moved between libraries, with a reporter per server.
@MainActor
@Suite("Playback session")
struct PlaybackSessionTests {
    final class MemoryScope: QueueScopeStore {
        let key = Mutex<String?>(nil)
        init(_ key: String? = nil) { self.key.withLock { $0 = key } }
        func load() -> String? { key.withLock { $0 } }
        func save(_ key: String?) { self.key.withLock { $0 = key } }
    }

    /// Every server's outbox in memory, and whether sign-out removed them.
    final class MemoryOutboxes: Sendable {
        let stores = Mutex<[String: PlexReporterTests.MemoryOutbox]>([:])
        let removed = Mutex(false)

        func store(_ serverID: String) -> PlexReporterTests.MemoryOutbox {
            stores.withLock { stores in
                if let store = stores[serverID] { return store }
                let store = PlexReporterTests.MemoryOutbox()
                stores[serverID] = store
                return store
            }
        }

        var outboxes: PlaybackSession.Outboxes {
            PlaybackSession.Outboxes(
                store: { self.store($0) },
                removeAll: {
                    self.removed.withLock { $0 = true }
                    self.stores.withLock { $0 = [:] }
                })
        }
    }

    static let otherID = "demo-machine-0002"
    static let otherBase = "https://203-0-113-30.demo3.plex.direct:32400"

    let engine = PlayerTests.FakeEngine()
    let queue = PlayerTests.MemoryStore()
    let outboxes = MemoryOutboxes()
    let network = FakePlexNetwork()

    func makeSession(scope: MemoryScope = MemoryScope()) -> PlaybackSession {
        PlaybackSession(
            engine: engine, queueStore: queue, scope: scope, outboxes: outboxes.outboxes,
            log: { _ in }, reportLog: { _ in })
    }

    func server(_ connection: PlexServerConnection) -> PlaybackSession.Library {
        .server(connection, PlayerTests.FakeSource())
    }

    /// A second made-up server on the same fake network.
    func otherConnection() -> PlexServerConnection {
        let server = PlexServer(
            name: "Attic Server", clientIdentifier: Self.otherID,
            accessToken: PlexToken("demo-other-token-not-real"), isOwned: true, isPresent: true,
            httpsRequired: false,
            connections: [DemoServer.connection(Self.otherBase, address: "203.0.113.30")])
        network.route(
            Self.otherBase + "/identity",
            .json(200, #"{"MediaContainer":{"size":0,"machineIdentifier":"\#(Self.otherID)"}}"#))
        return PlexServerConnection(server: server, identity: Demo.identity, transport: network)
    }

    // MARK: Reporters

    @Test("Opening a server makes its reporter, and opening it again keeps the same one")
    func reporterPerServer() async throws {
        let session = makeSession()
        let connection = DemoServer.connection(on: network)

        await session.open(server(connection))
        let first = try #require(session.reporter)
        await session.open(server(connection))

        #expect(session.reporter === first)
        #expect(session.libraryKey == "server:" + DemoServer.machineID)
    }

    @Test("The demo has no reporter")
    func demoHasNoReporter() async {
        let session = makeSession()
        await session.open(server(DemoServer.connection(on: network)))
        await session.open(.demo(PlayerTests.FakeSource()))

        #expect(session.reporter == nil)
        #expect(session.libraryKey == "demo")
    }

    @Test("Switching server makes a new reporter; the old server's outbox waits and goes out when it's chosen again")
    func switchingServerKeepsOutbox() async throws {
        // The first server is away: a play it hasn't taken waits in its outbox.
        let waiting = PlexReport(.scrobble(ratingKey: "1043"), date: .now)
        try outboxes.store(DemoServer.machineID).save([waiting])
        let first = DemoServer.connection(on: network)
        let other = otherConnection()
        let session = makeSession()

        await session.open(server(first))
        let firstReporter = try #require(session.reporter)
        await firstReporter.idle()
        await session.open(server(other))

        #expect(session.reporter !== firstReporter)
        #expect(outboxes.store(DemoServer.machineID).current == [waiting])

        // The first server answers again and is chosen again: its outbox is sent.
        PlexReporterTests.online(network)
        await session.open(server(first))
        await session.reporter?.idle()

        #expect(outboxes.store(DemoServer.machineID).current.isEmpty)
        let scrobbles = network.requests.filter { $0.url?.path() == "/:/scrobble" }
        #expect(scrobbles.count == 1)
        #expect(scrobbles.first?.url?.host() == "192-168-1-20.demo.plex.direct")
    }

    @Test("Offline, reports wait in the server's outbox; when it answers they go out and the queue stays")
    func offlineReportsWait() async throws {
        // #128: the shelf opened from the cache and the server hasn't answered.
        let waiting = PlexReport(.scrobble(ratingKey: "1043"), date: .now)
        try outboxes.store(DemoServer.machineID).save([waiting])
        let session = makeSession()

        await session.open(.offline(serverID: DemoServer.machineID, PlayerTests.FakeSource()))
        let offlineReporter = try #require(session.reporter)
        await session.player.play(["a1", "a2"])
        await offlineReporter.idle()

        #expect(session.libraryKey == "server:" + DemoServer.machineID)
        #expect(outboxes.store(DemoServer.machineID).current.contains(waiting))
        #expect(network.requests.isEmpty)

        PlexReporterTests.online(network)
        await session.open(server(DemoServer.connection(on: network)))
        await session.reporter?.idle()

        #expect(session.reporter !== offlineReporter)
        #expect(session.player.queue.current?.item == "a1")
        #expect(!outboxes.store(DemoServer.machineID).current.contains(waiting))
        #expect(network.requests.contains { $0.url?.path() == "/:/scrobble" })
    }

    @Test("Playing tracks from disk plays them in their order from the one asked for")
    func playsTracksOnDisk() async {
        let session = makeSession()
        await session.open(.offline(serverID: DemoServer.machineID, PlayerTests.FakeSource()))
        let tracks = ["t1", "t2", "t3"].map {
            TrackInfo(ratingKey: $0, title: $0, artist: "", album: "", duration: 10, part: nil)
        }
        await session.play(tracks, startingAt: "t2")
        #expect(session.player.queue.current?.item == "t2")
        #expect(await session.catalog.info(for: "t3")?.title == "t3")
    }

    @Test("Sign-out drops the reporter, empties the queue and deletes every waiting outbox")
    func signOutDeletesOutboxes() async throws {
        let session = makeSession()
        await session.open(server(DemoServer.connection(on: network)))
        await session.player.play(["a1", "a2"])

        await session.signOut()

        #expect(session.reporter == nil)
        #expect(session.libraryKey == nil)
        #expect(outboxes.removed.withLock { $0 })
        #expect(session.player.queue == PlayQueue())
        #expect(session.player.status == .stopped)
    }

    // MARK: The queue

    @Test("The saved queue comes back at launch into the library it was saved from")
    func restoresIntoSameLibrary() async {
        var saved = PlayQueue<String>()
        saved.play(["a1", "a2"], startingAt: 1)
        try? queue.save(saved)
        let session = makeSession(scope: MemoryScope("demo"))

        await session.open(.demo(PlayerTests.FakeSource()))

        #expect(session.player.queue.current?.item == "a2")
        #expect(session.player.status == .paused)
    }

    @Test("A queue saved from another library is emptied, not played from this one")
    func clearsQueueFromOtherLibrary() async throws {
        var saved = PlayQueue<String>()
        saved.play(["a1", "a2"])
        try queue.save(saved)
        let scope = MemoryScope("server:" + DemoServer.machineID)
        let session = makeSession(scope: scope)

        await session.open(.demo(PlayerTests.FakeSource()))

        #expect(session.player.queue == PlayQueue())
        #expect(try queue.load()?.current == nil)
        #expect(scope.load() == "demo")
    }

    @Test("Opening another library stops what played and empties the queue")
    func switchingLibraryStops() async {
        let session = makeSession()
        await session.open(.demo(PlayerTests.FakeSource()))
        await session.player.play(["a1", "a2"])

        await session.open(server(DemoServer.connection(on: network)))

        #expect(session.player.queue == PlayQueue())
        #expect(engine.current == nil)
    }

    @Test("Play on an album queues its tracks in order and starts the first")
    func playAlbum() async throws {
        let library = DemoPlexLibrary()
        let album = try #require(library.allAlbums.first)
        let tracks = try await library.tracks(album: album.ratingKey)
        let session = makeSession()
        await session.open(.demo(PlayerTests.FakeSource()))

        try await session.play(album: album.ratingKey, from: library)

        #expect(session.player.queue.source.map(\.item) == tracks.map(\.ratingKey))
        #expect(session.player.queue.current?.item == tracks.first?.ratingKey)
        #expect(session.player.status == .playing)
        #expect(await session.catalog.info(for: tracks[0].ratingKey)?.title == tracks[0].title)
    }

    @Test("Play from a track queues the whole album and starts at that track")
    func playAlbumFromTrack() async throws {
        let library = DemoPlexLibrary()
        let album = try #require(library.allAlbums.first)
        let tracks = try await library.tracks(album: album.ratingKey)
        try #require(tracks.count > 2)
        let session = makeSession()
        await session.open(.demo(PlayerTests.FakeSource()))

        try await session.play(album: album.ratingKey, from: library, startingAt: tracks[2].ratingKey)

        #expect(session.player.queue.source.map(\.item) == tracks.map(\.ratingKey))
        #expect(session.player.queue.current?.item == tracks[2].ratingKey)
    }

    @Test("A station's tracks play in their order, remembered in the catalog")
    func playStation() async throws {
        let library = DemoPlexLibrary()
        let station = try #require(try await library.stations(section: DemoPlexLibrary.musicSection).first)
        let tracks = try await library.tracks(station: station, count: 50)
        let session = makeSession()
        await session.open(.demo(PlayerTests.FakeSource()))

        await session.play(tracks: tracks)

        #expect(session.player.queue.source.map(\.item) == tracks.map(\.ratingKey))
        #expect(session.player.queue.current?.item == tracks.first?.ratingKey)
        #expect(session.player.status == .playing)
        #expect(await session.catalog.info(for: tracks[1].ratingKey)?.title == tracks[1].title)
    }

    @Test("A smart playlist's cached tracks play from the chosen one, named in the catalog")
    func playCachedTracks() async throws {
        let library = DemoPlexLibrary()
        let plex = try #require(library.allAlbums.first)
        let album = Album(plex)
        let tracks = try await library.tracks(album: plex.ratingKey).map(Track.init)
        try #require(tracks.count > 1)
        let session = makeSession()
        await session.open(.demo(PlayerTests.FakeSource()))

        await session.play(tracks.map { TrackInfo($0, album: album) }, startingAt: 1)

        #expect(session.player.queue.source.map(\.item) == tracks.map(\.id))
        #expect(session.player.queue.current?.item == tracks[1].id)
        let info = try #require(await session.catalog.info(for: tracks[0].id))
        #expect(info.album == album.title && info.albumID == album.id)
        #expect(info.part?.key == tracks[0].streamPath)
    }

    @Test("A Plex playlist's tracks play in its order")
    func playPlexPlaylist() async throws {
        let library = DemoPlexLibrary()
        let playlist = try #require(try await library.playlists().first)
        let tracks = try await library.tracks(playlist: playlist)
        let session = makeSession()
        await session.open(.demo(PlayerTests.FakeSource()))

        await session.play(tracks: tracks)

        #expect(session.player.queue.source.map(\.item) == tracks.map(\.ratingKey))
    }

    @Test("Play from a track the album doesn't have starts at its first track")
    func playAlbumFromUnknownTrack() async throws {
        let library = DemoPlexLibrary()
        let album = try #require(library.allAlbums.first)
        let tracks = try await library.tracks(album: album.ratingKey)
        let session = makeSession()
        await session.open(.demo(PlayerTests.FakeSource()))

        try await session.play(album: album.ratingKey, from: library, startingAt: "no-such-track")

        #expect(session.player.queue.current?.item == tracks.first?.ratingKey)
    }
}
