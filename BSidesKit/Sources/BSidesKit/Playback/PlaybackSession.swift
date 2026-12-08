import Foundation

/// The app's one `Player`, pointed at whichever library is open, with a `PlexReporter` for the
/// chosen server next to it (#43, #58). It has no UI and no system services, so tests drive it
/// with a fake engine; the app adds `NowPlaying` and calls `flush()` when the network returns.
///
/// - **One queue:** the player keeps one saved queue, of one library's rating keys. Keys belong to
///   a server, so the queue is restored at launch only into the library it was saved from
///   (`QueueScopeStore`), and is emptied when another library opens.
/// - **One reporter per server:** opening a server makes its reporter, with that server's own
///   outbox file; switching server drops the old reporter, and its outbox file stays on disk
///   until that server is chosen again. The demo has none.
/// - **Sign-out** deletes every waiting outbox (docs/decisions.md → 2026-12-07 · Sign-out drops
///   waiting play reports).
@MainActor
public final class PlaybackSession {
    /// A library to play from.
    public enum Library {
        /// The made-up demo library, with its own source of made-up audio.
        case demo(any TrackSource)
        /// A Plex server, with the source that streams from it.
        case server(PlexServerConnection, any TrackSource)
        /// A server that can't be reached yet, by its machine identifier, with a source that
        /// plays only what's on disk (#128). Its queue is the server's: when the server answers,
        /// opening `.server` keeps it, and the reports that waited go out.
        case offline(serverID: String, any TrackSource)

        var key: String {
            switch self {
            case .demo: "demo"
            case .server(let connection, _): "server:" + connection.server.id
            case .offline(let serverID, _): "server:" + serverID
            }
        }

        var source: any TrackSource {
            switch self {
            case .demo(let source), .server(_, let source), .offline(_, let source): source
            }
        }
    }

    /// Where each server's reports wait, and how sign-out removes them all.
    public struct Outboxes: Sendable {
        public var store: @Sendable (_ serverID: String) -> (any PlexOutboxStore)?
        public var removeAll: @Sendable () -> Void

        public init(
            store: @escaping @Sendable (_ serverID: String) -> (any PlexOutboxStore)?,
            removeAll: @escaping @Sendable () -> Void
        ) {
            self.store = store
            self.removeAll = removeAll
        }

        /// `FilePlexOutboxStore` in Application Support.
        public static let files = Outboxes(
            store: { try? FilePlexOutboxStore.standard(serverID: $0) },
            removeAll: {
                guard let folder = try? FilePlexOutboxStore.standardFolder() else { return }
                try? FilePlexOutboxStore.removeEvery(in: folder)
            })
    }

    public let player: Player
    /// The tracks the app listed, so playing an album doesn't ask the server for each track.
    public let catalog: TrackCatalog
    /// The open server's reporter; `nil` for the demo and when no server is open.
    public private(set) var reporter: PlexReporter?
    /// The open library: `demo`, `server:<machine id>`, or `nil`.
    public private(set) var libraryKey: String?

    private let router: RoutingTrackSource
    private let scope: any QueueScopeStore
    private let outboxes: Outboxes
    private let reportLog: @Sendable (String) -> Void
    private var reporterConnection: PlexServerConnection?
    /// The server the reporter reports to, connected or not.
    private var reporterServerID: String?

    public init(
        engine: any AudioEngine,
        queueStore: (any QueueStore)?,
        scope: any QueueScopeStore,
        outboxes: Outboxes,
        catalog: TrackCatalog = TrackCatalog(),
        log: @escaping @Sendable (String) -> Void = Player.unifiedLog,
        reportLog: @escaping @Sendable (String) -> Void = PlexReporter.unifiedLog
    ) {
        let router = RoutingTrackSource()
        self.router = router
        self.player = Player(engine: engine, source: router, store: queueStore, log: log)
        self.catalog = catalog
        self.scope = scope
        self.outboxes = outboxes
        self.reportLog = reportLog
    }

    // MARK: Libraries

    /// Plays from `library` from now on. The first library opened after launch gets the queue
    /// saved last time, if it was saved from that library; a different library empties it.
    public func open(_ library: Library) async {
        let key = library.key
        let isNew = key != libraryKey
        if isNew, libraryKey != nil {
            // Stopping first lets the old server's reporter see the stop.
            await clearQueue()
        }
        if isNew { await catalog.forgetAll() }
        await router.use(library.source)
        switch library {
        case .demo:
            dropReporter()
        case .server(let connection, _):
            if reporterConnection !== connection {
                // The old reporter goes first: an offline one shares this server's outbox file.
                reporter = nil
                reporter = PlexReporter(
                    player: player, connection: connection,
                    store: outboxes.store(connection.server.id), log: reportLog)
                reporterConnection = connection
                reporterServerID = connection.server.id
            }
        case .offline(let serverID, _):
            // Updates wait in the server's outbox until it answers (#11, #128).
            if reporter == nil || reporterConnection != nil || reporterServerID != serverID {
                reporter = nil
                reporter = PlexReporter(
                    player: player, connection: UnreachablePlexServer(),
                    store: outboxes.store(serverID), log: reportLog)
                reporterConnection = nil
                reporterServerID = serverID
            }
        }
        guard isNew else { return }
        let firstOpen = libraryKey == nil
        libraryKey = key
        if firstOpen, scope.load() == key {
            await player.restore()
        } else {
            await clearQueue()
        }
        scope.save(key)
    }

    /// Stops and forgets the open library, such as when the user leaves the demo.
    public func close() async {
        await clearQueue()
        dropReporter()
        await router.use(nil)
        await catalog.forgetAll()
        libraryKey = nil
        scope.save(nil)
    }

    /// Sign-out: closes the library and deletes every server's waiting reports.
    public func signOut() async {
        await close()
        outboxes.removeAll()
    }

    // MARK: Playing

    /// Plays an album from its first track, or from the track `startingAt` names, as when the
    /// Mac's inspector plays a track from the list (#22); the rest of the album follows. Its
    /// tracks come from `library`, the server's or the demo's; the catalog keeps them so each
    /// track starts without another request. A track the album doesn't have plays from the top.
    public func play(album: String, from library: any PlexLibrary, startingAt track: String? = nil) async throws {
        let tracks = try await library.tracks(album: album)
        await play(tracks.map(TrackInfo.init), startingAt: track)
    }

    /// Plays `tracks` in their order from the one `startingAt` names, or from the first, as for
    /// an album's tracks on disk when the server can't be reached (#128).
    public func play(_ tracks: [TrackInfo], startingAt track: String? = nil) async {
        guard !tracks.isEmpty else { return }
        await catalog.remember(tracks)
        // Shuffled, playing the album starts from any of its tracks, as in the Music app (#77).
        let index =
            track.flatMap { key in tracks.firstIndex { $0.ratingKey == key } }
            ?? (player.queue.isShuffled ? Int.random(in: tracks.indices) : 0)
        await player.play(tracks.map(\.ratingKey), startingAt: index)
    }

    /// Plays `tracks` in their order, such as a radio station's (#107); the catalog keeps them so
    /// each starts without another request.
    public func play(tracks: [PlexTrack]) async {
        guard !tracks.isEmpty else { return }
        await catalog.remember(tracks.map(TrackInfo.init))
        await player.play(tracks.map(\.ratingKey))
    }

    /// Plays tracks the app already knows, such as a smart playlist's from the library cache
    /// (#127), from the one at `index`; the catalog keeps them so each starts without another
    /// request.
    public func play(_ infos: [TrackInfo], startingAt index: Int = 0) async {
        guard !infos.isEmpty else { return }
        await catalog.remember(infos)
        await player.play(infos.map(\.ratingKey), startingAt: min(max(index, 0), infos.count - 1))
    }

    /// Sends the reports that waited, such as when the network or the app comes back.
    public func flush() {
        reporter?.flush()
    }

    /// Saves the queue and the position, such as when the app goes to the background.
    public func save() {
        player.save()
    }

    // MARK: Helpers

    private func clearQueue() async {
        await player.editQueue { $0.clear() }
    }

    private func dropReporter() {
        reporter = nil
        reporterConnection = nil
        reporterServerID = nil
    }
}

/// Remembers which library the saved queue's rating keys belong to (#43).
public protocol QueueScopeStore: Sendable {
    func load() -> String?
    func save(_ key: String?)
}

/// Keeps the queue's library in `UserDefaults`: only `demo` or `server:<machine id>`, nothing
/// secret.
public struct UserDefaultsQueueScopeStore: QueueScopeStore {
    public static let key = "queueLibrary"

    public init() {}

    public func load() -> String? {
        StorageLocation.defaults.string(forKey: Self.key)
    }

    public func save(_ key: String?) {
        StorageLocation.defaults.set(key, forKey: Self.key)
    }
}
