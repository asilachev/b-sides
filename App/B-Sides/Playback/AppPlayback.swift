import BSidesDemo
import BSidesKit
import Foundation
import Network
import SwiftUI
import os

extension EnvironmentValues {
    /// The app's playback, for the shelf's Play button and the Mac's toolbar.
    @Entry var playback: AppPlayback?
}

/// The app's playback (#43, #58): one `PlaybackSession`, with its `Player` on AVFoundation and the
/// queue saved in Application Support, `NowPlaying` for the lock screen, Control Center, the Mac's
/// Now Playing and the media keys, and a watch on the network that sends Plex the reports that
/// waited while it was away.
///
/// It follows `ConnectModel`: the shelf's library is the one that plays, and the chosen server's
/// connection is the one that streams and hears the reports.
@MainActor
final class AppPlayback {
    let session: PlaybackSession
    var player: Player { session.player }

    private let nowPlaying: NowPlaying
    private let path = NWPathMonitor()
    /// The tracks the app listed, so the Mac's Now Playing list can show their titles (#70, #193).
    let catalog = TrackCatalog()
    /// Where the seekprint's levels come from: the demo's made-up ones, or the chosen server's
    /// loudness analysis, kept in Caches (#79). `nil` before a library opens.
    private(set) var levels: (any TrackLevelsSource)?
    /// The audio kept on disk: tracks that played and the ones queued next, and what can play
    /// when the server can't be reached (#128).
    /// Downloads (#23) on the iPhone go through a background session, so they go on while the
    /// app is suspended.
    let offline = OfflineAudio(
        root: try? AudioStore.defaultRoot(), limit: AudioCacheLimit.load(),
        downloadFetcher: AppPlayback.downloadFetcher)

    #if os(iOS)
        /// The background session's fetcher, which the app delegate hands the system's events to.
        /// Made on first use, after the run's isolation is set (#74).
        static let backgroundFetcher = BackgroundAudioFetcher()
        private static var downloadFetcher: (any AudioFetcher)? { backgroundFetcher }
    #else
        private static var downloadFetcher: (any AudioFetcher)? { nil }
    #endif
    /// The playing track's format and rating, from its own metadata (#78), and its lyrics and
    /// its album's and artist's summaries (#80). `nil` before a library opens.
    private(set) var details: TrackDetailsStore?
    /// The library the session plays from, so a refresh that keeps it changes nothing.
    private var followed: AnyHashable?
    private var autoplayed = false
    private var following: Task<Void, Never>?
    /// The model `follow` follows, for downloads, which list an album's tracks from its library.
    private weak var model: ConnectModel?
    private var prefetching: Task<Void, Never>?
    /// Hears every rating the user gives, such as Last.fm's loves (#129).
    var onRate: ((_ item: String, _ stars: Double?) async -> Void)?

    init() {
        session = PlaybackSession(
            engine: QueuePlayerEngine(),
            queueStore: try? FileQueueStore.standard(),
            scope: UserDefaultsQueueScopeStore(),
            outboxes: .files,
            catalog: catalog)
        nowPlaying = NowPlaying(player: session.player)
        // The tracks queued next are fetched to disk ahead, so they play with no network
        // (#128), after the playing track's copy; a skip stops the fetches it left behind (#186).
        prefetching = Task { [player = session.player, offline] in
            let near = Observations { @MainActor in
                NearTracks(
                    playing: player.queue.current?.item,
                    upcoming: Array(player.queue.rest.prefix(CachingTrackSource.prefetchCount).map(\.item)))
            }
            // The queue changes with every save of the elapsed time; only a move matters.
            var last: NearTracks?
            for await tracks in near where tracks != last {
                last = tracks
                await offline.follow(playing: tracks.playing, upcoming: tracks.upcoming)
            }
        }
        // The volume the user left, apart from the system's (#70).
        if let volume = StorageLocation.defaults.object(forKey: Self.volumeKey) as? Double {
            session.player.setVolume(volume)
        }
        path.pathUpdateHandler = { [weak self] path in
            guard path.status == .satisfied else { return }
            Task { @MainActor in self?.session.flush() }
        }
        path.start(queue: .main)
    }

    isolated deinit {
        path.cancel()
        following?.cancel()
        prefetching?.cancel()
    }

    // MARK: Following the library

    /// Follows `model` for as long as the app runs: the player points at what the shelf shows
    /// after every change. Not a view's `.task(id:)`, which on the Mac sometimes never ran again
    /// once the phase turned `.ready`, leaving no library open (#90).
    func follow(_ model: ConnectModel) {
        self.model = model
        following?.cancel()
        following = Task { [weak self] in
            await model.follow { _ in await self?.update(to: model) }
        }
    }

    /// Points the player at what `model` shows: the demo, the chosen server once it answers, or
    /// nothing after leaving the demo or signing out.
    private func update(to model: ConnectModel) async {
        switch model.phase {
        case .ready(let loaded):
            await open(model, isDemo: loaded.isDemo)
            await autoplayIfAsked(loaded, model: model)
        case .signedOut:
            // Only a server's shelf signs out; the demo's leaves to the same screen.
            if session.libraryKey?.hasPrefix("server:") == true {
                await session.signOut()
            } else if session.libraryKey != nil {
                await session.close()
            }
            await offline.close()
            followed = nil
            levels = nil
            details = nil
        default:
            break
        }
    }

    /// Opens the shelf's library in the session, once per library: the demo, or the chosen
    /// server once its connection exists. A shelf opened from the cache has none until the
    /// server answers.
    private func open(_ model: ConnectModel, isDemo: Bool) async {
        let server = model.library as? PlexServerLibrary
        let route = PlaybackRoute(
            isDemo: isDemo, hasConnection: server != nil && !Self.forcedOffline,
            serverID: isDemo ? nil : model.choice?.serverID)
        let identity: AnyHashable
        switch route {
        case .none: return
        case .demo: identity = "demo"
        case .server: identity = server.map { ObjectIdentifier($0.connection) }
        case .offline(let serverID): identity = "offline:" + serverID
        }
        guard followed != identity else { return }
        let library: PlaybackSession.Library
        let levels: (any TrackLevelsSource)?
        let details: TrackDetailsStore?
        switch route {
        case .none:
            return
        case .demo:
            guard let demo = model.library as? DemoPlexLibrary else { return }
            details = TrackDetailsStore(
                fetch: { try await demo.track(ratingKey: $0) },
                lyrics: { try await demo.lyrics(stream: $0) },
                summary: { try await demo.summary(ratingKey: $0) })
            let folder = (try? DemoTrackSource.defaultFolder()) ?? FileManager.default.temporaryDirectory
            let source = DemoTrackSource(library: demo, catalog: catalog, folder: folder)
            // `-BSidesOffline YES` plays the demo as if its server were away (#128).
            let upstream: (any TrackSource)? = Self.forcedOffline ? nil : source
            library = .demo(
                await offline.open(server: "demo", upstream: upstream, catalog: catalog) ?? source)
            levels = DemoTrackLevels()
        case .server:
            guard let server else { return }
            let connection = server.connection
            details = TrackDetailsStore(
                fetch: { try await PlexServerLibrary(connection: connection).track(ratingKey: $0) },
                lyrics: { try await PlexServerLibrary(connection: connection).lyrics(stream: $0) },
                summary: { try await PlexServerLibrary(connection: connection).summary(ratingKey: $0) })
            let streaming = PlexTrackSource(connection: server.connection, catalog: catalog)
            let source = await offline.open(
                server: server.connection.server.clientIdentifier, upstream: streaming,
                catalog: catalog)
            library = .server(server.connection, source ?? streaming)
            levels = PlexTrackLevels(
                connection: server.connection,
                cache: try? TrackLevelsCache.standard(server: await server.connection.server.clientIdentifier))
        case .offline(let serverID):
            // The shelf opened from the cache and the server hasn't answered: what's on disk
            // plays, and reports wait in the server's outbox (#128).
            guard let source = await offline.open(server: serverID, upstream: nil, catalog: catalog)
            else { return }
            library = .offline(serverID: serverID, source)
            // The seekprint's levels, the format and the rating come from the server, so they
            // show none until it answers.
            levels = nil
            details = nil
        }
        followed = identity
        self.levels = levels
        self.details = details
        await session.open(library)
        #if DEBUG
            Self.logger.notice(
                "Opened \(self.session.libraryKey ?? "nothing", privacy: .public): \(String(describing: self.player.status), privacy: .public) at \(Int(self.player.elapsed)) s, reporter \(self.session.reporter != nil), volume \(self.player.volume)")
            Self.logger.notice(
                "Audio on disk: \(String(describing: route), privacy: .public), \(self.offline.usage) bytes, \(self.offline.availability.albumsOnDisk.count) albums, offline \(self.offline.availability.isOffline), downloads \(self.offline.downloads.map { "\($0.id) \($0.onDisk)/\($0.total)" }.joined(separator: ", "), privacy: .public)")
        #endif
    }

    // MARK: Playing

    /// Plays the album from its first track, or from `track` (the Mac inspector's track list,
    /// #22), its tracks from the library on the shelf.
    /// Whether a new download can start: it needs the server to list the album's tracks.
    var canDownload: Bool {
        model?.library != nil && offline.source?.isOffline == false
    }

    /// Downloads an album for offline (#23): its tracks come from the server, so it needs the
    /// server to answer; its files then come in the background.
    func download(_ album: ShelfAlbum) async {
        guard canDownload, let library = model?.library else { return }
        do {
            let tracks = try await library.tracks(album: album.id).map(TrackInfo.init)
            await catalog.remember(tracks)
            await offline.download(album: album.id, title: album.title, artist: album.artist, tracks: tracks)
        } catch {
            Self.logger.error("Couldn't list an album's tracks to download: \(PlexToken.redacting("\(error)"), privacy: .public)")
        }
    }

    func play(album id: String, from model: ConnectModel, startingAt track: String? = nil) async {
        if offline.source?.isOffline == true {
            // Only the album's tracks on disk can play (#128).
            await session.play(await offline.tracks(album: id), startingAt: track)
            return
        }
        guard let library = model.library else { return }
        do {
            try await session.play(album: id, from: library, startingAt: track)
        } catch {
            Self.logger.error("Couldn't list an album's tracks: \(PlexToken.redacting("\(error)"), privacy: .public)")
        }
    }

    /// Plays a radio station from the shelf's server (#107): the server makes its tracks, and they
    /// play in that order. Throws when the server can't, so the tile can say so.
    func play(station: PlexStation, from model: ConnectModel) async throws {
        guard let library = model.library else { throw PlexError.serverUnreachable }
        let tracks = try await library.tracks(station: station, count: Self.stationLength)
        guard !tracks.isEmpty else { throw PlexError.notFound(station.key) }
        await session.play(tracks: tracks)
        #if DEBUG
            Self.logger.notice(
                "Station: \(station.title, privacy: .public), \(tracks.count) tracks, \(String(describing: self.player.status), privacy: .public)")
        #endif
    }

    /// Plays a smart playlist's tracks (#127), from the one at `index`. They come from the library
    /// cache or were just listed, so they start without another request.
    func play(smart tracks: [Track], albums: [Album], startingAt index: Int = 0) async {
        let byID = Dictionary(albums.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        await session.play(
            tracks.map { TrackInfo($0, album: $0.albumID.flatMap { byID[$0] }) }, startingAt: index)
        #if DEBUG
            Self.logger.notice(
                "Smart playlist: \(tracks.count) tracks from \(index), \(String(describing: self.player.status), privacy: .public)")
        #endif
    }

    /// Plays one of the server's own playlists (#127), from the track at `index`.
    func play(plexTracks tracks: [PlexTrack], startingAt index: Int = 0) async {
        await session.play(tracks.map(TrackInfo.init), startingAt: index)
        #if DEBUG
            Self.logger.notice(
                "Plex playlist: \(tracks.count) tracks from \(index), \(String(describing: self.player.status), privacy: .public)")
        #endif
    }

    /// How many of a station's tracks to queue: about ten hours of music, and the most another
    /// client asked for in a window (docs/research.md → Plex API → Stations).
    static let stationLength = 200

    /// The app went to the background or quit: keep the queue and the position.
    func save() {
        session.save()
    }

    /// The app came back: send what waited.
    func flush() {
        session.flush()
    }

    private static let logger = Logger(subsystem: "com.silachev.bsides", category: "playback")

    /// `-BSidesOffline YES` in a debug build plays as if the server couldn't be reached: only
    /// what's on disk plays and the rest of the shelf is dimmed, to check offline mode with the
    /// demo (#128).
    static var forcedOffline: Bool {
        #if DEBUG
            UserDefaults.standard.bool(forKey: "BSidesOffline")
        #else
            false
        #endif
    }

    /// `-BSidesAutoplay YES` in a debug build plays the album in the middle of the shelf once the
    /// shelf opens, for screenshots and for checking playback without a click.
    private func autoplayIfAsked(_ loaded: LoadedLibrary, model: ConnectModel) async {
        #if DEBUG
            guard !autoplayed, UserDefaults.standard.bool(forKey: "BSidesAutoplay"),
                !loaded.albums.isEmpty
            else { return }
            autoplayed = true
            // The shelf's own order (SortedShelf, #14), so it's the album the shelf shows.
            let order = StorageLocation.defaults.string(forKey: "ShelfOrder")
                .flatMap(AlbumOrder.init(rawValue:)) ?? .artist
            let albums = order.sorted(loaded.albums)
            let index = ShelfScroll.index(of: BSidesApp.launchPosition, count: albums.count)
            // `-BSidesDownload <n>` also downloads the n albums after it, to check downloads
            // without a click (#23).
            let downloads = UserDefaults.standard.integer(forKey: "BSidesDownload")
            for album in albums.dropFirst(index + 1).prefix(downloads) {
                await download(ShelfAlbum(album))
            }
            if downloads > 0 {
                Self.logger.notice(
                    "Downloads: \(self.offline.downloads.map { "\($0.id) \($0.onDisk)/\($0.total)" }.joined(separator: ", "), privacy: .public)")
            }
            await play(album: albums[index].id, from: model)
            Self.logger.notice(
                "Autoplay: \(String(describing: self.player.status), privacy: .public), track \(self.player.track?.item ?? "none", privacy: .public)")
        #endif
    }
}

/// The playing track and the ones queued next, which the audio cache keeps (#186).
private struct NearTracks: Equatable, Sendable {
    var playing: String?
    var upcoming: [String]
}
