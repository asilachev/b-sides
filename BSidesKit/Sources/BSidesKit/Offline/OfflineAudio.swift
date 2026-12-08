import Foundation
import Observation

/// The size limit of the audio kept on disk, set in Settings (#128).
public enum AudioCacheLimit {
    public static let gigabyte: Int64 = 1_000_000_000
    /// The choices Settings offers.
    public static let choices: [Int64] = [1, 2, 5, 10, 20, 50].map { $0 * gigabyte }
    /// About fifteen albums in FLAC, or fifty in AAC.
    public static let standard: Int64 = 5 * gigabyte
    /// The key in `StorageLocation.defaults`, so an isolated run keeps its own (#74).
    public static let key = "AudioCacheLimit"

    /// The saved limit, or the standard one.
    public static func load(from defaults: UserDefaults = StorageLocation.defaults) -> Int64 {
        let saved = Int64(defaults.integer(forKey: key))
        return saved > 0 ? saved : standard
    }

    public static func save(_ bytes: Int64, to defaults: UserDefaults = StorageLocation.defaults) {
        defaults.set(Int(bytes), forKey: key)
    }
}

/// What the player opens for the library on the shelf (#43, #128).
public enum PlaybackRoute: Hashable, Sendable {
    /// Nothing to play from yet.
    case none
    case demo
    /// The chosen server, which answered.
    case server
    /// The chosen server, which hasn't answered: only what's on disk plays.
    case offline(serverID: String)

    /// - Parameters:
    ///   - isDemo: the shelf shows the demo.
    ///   - hasConnection: the chosen server answered, so the model has its library.
    ///   - serverID: the chosen server's machine identifier, when a server's shelf shows.
    public init(isDemo: Bool, hasConnection: Bool, serverID: String?) {
        if isDemo {
            self = .demo
        } else if hasConnection {
            self = .server
        } else if let serverID {
            self = .offline(serverID: serverID)
        } else {
            self = .none
        }
    }
}

/// Which albums on the shelf can play: all of them online, and offline only those with tracks
/// on disk; the others are dimmed (#128).
public struct OfflineAvailability: Hashable, Sendable {
    /// The server can't be reached.
    public var isOffline: Bool
    /// Tracks on disk, by album rating key.
    public var albumsOnDisk: [String: Int]

    public init(isOffline: Bool = false, albumsOnDisk: [String: Int] = [:]) {
        self.isOffline = isOffline
        self.albumsOnDisk = albumsOnDisk
    }

    public func canPlay(album id: String) -> Bool {
        !isOffline || albumsOnDisk[id, default: 0] > 0
    }

    /// The opacity of an album that can't play now.
    public static let dimmedOpacity = 0.3
}

/// A downloaded album as the Offline view and the Download buttons show it (#23).
public struct DownloadStatus: Hashable, Sendable, Identifiable {
    public var album: DownloadedAlbum
    /// Its tracks on disk.
    public var onDisk: Int
    public var bytes: Int64
    /// Its tracks are being fetched now.
    public var isActive: Bool

    public var id: String { album.albumID }
    public var total: Int { album.tracks.count }
    public var isComplete: Bool { onDisk >= total }
    /// 0…1.
    public var fraction: Double { total == 0 ? 1 : Double(min(onDisk, total)) / Double(total) }

    public init(album: DownloadedAlbum, onDisk: Int, bytes: Int64, isActive: Bool) {
        self.album = album
        self.onDisk = onDisk
        self.bytes = bytes
        self.isActive = isActive
    }

    /// What the Offline view says under the album: "12 tracks · 340 MB", or how far it got.
    public func summary(bytes text: String) -> String {
        if isComplete { return "\(total) \(total == 1 ? "track" : "tracks") · \(text)" }
        if isActive { return "Downloading \(onDisk) of \(total)" }
        return "\(onDisk) of \(total) · waiting for the server"
    }
}

/// The audio on disk for the library that's open, for the player, Settings and the Offline view
/// (#128, #23): it opens one `AudioStore` per server, wraps the library's source in a
/// `CachingTrackSource`, and shows the store's size, its downloads and which albums can play
/// offline.
@MainActor
@Observable
public final class OfflineAudio {
    /// The bytes on disk for the open library, downloads included.
    public private(set) var usage: Int64 = 0
    /// The bytes of what played and was fetched ahead, which the limit counts.
    public private(set) var cacheUsage: Int64 = 0
    /// The bytes of downloaded albums, which the limit doesn't count.
    public private(set) var downloadUsage: Int64 = 0
    public private(set) var limit: Int64
    public private(set) var availability = OfflineAvailability()
    /// The open library's downloads, newest first.
    public private(set) var downloads: [DownloadStatus] = []
    /// The source the player plays through; `nil` before a library opens.
    @ObservationIgnored public private(set) var source: CachingTrackSource?

    @ObservationIgnored private let root: URL?
    @ObservationIgnored private let fetcher: any AudioFetcher
    @ObservationIgnored private let downloadFetcher: (any AudioFetcher)?
    @ObservationIgnored private let log: @Sendable (String) -> Void
    @ObservationIgnored private var server: String?
    @ObservationIgnored private var store: AudioStore?
    /// What `follow` last heard, for the source of a library that opens later.
    @ObservationIgnored private var near: (playing: String?, upcoming: [String])?

    /// - Parameters:
    ///   - root: where every server's store lives (`AudioStore.defaultRoot()`); `nil` keeps
    ///     nothing on disk, and every track streams.
    ///   - downloadFetcher: fetches downloads, `fetcher` when `nil`; on the iPhone a background
    ///     session (#23).
    public init(
        root: URL?, limit: Int64, fetcher: any AudioFetcher = URLSessionAudioFetcher(),
        downloadFetcher: (any AudioFetcher)? = nil,
        log: @escaping @Sendable (String) -> Void = Player.unifiedLog
    ) {
        self.root = root
        self.limit = limit
        self.fetcher = fetcher
        self.downloadFetcher = downloadFetcher
        self.log = log
    }

    /// The source for `server`'s library (`demo` for the demo's): plays what's on disk, and
    /// streams and keeps the rest through `upstream`, or with no `upstream` plays only what's on
    /// disk. Downloads that weren't finished go on. `nil` when the store can't open; the caller
    /// then plays `upstream` as it is.
    public func open(
        server: String, upstream: (any TrackSource)?, catalog: TrackCatalog
    ) async -> CachingTrackSource? {
        await source?.cancel()
        source = nil
        if self.server != server {
            store = nil
            near = nil
            self.server = server
        }
        guard let root else { return nil }
        if store == nil {
            do {
                store = try AudioStore(
                    directory: AudioStore.directory(in: root, server: server), limit: limit)
            } catch {
                log("Couldn't open the audio on disk: \(error)")
                return nil
            }
        }
        guard let store else { return nil }
        let source = CachingTrackSource(
            store: store, upstream: upstream, fetcher: fetcher, downloadFetcher: downloadFetcher,
            catalog: catalog, log: log,
            onStored: { [weak self] in Task { @MainActor in await self?.refresh() } })
        self.source = source
        availability.isOffline = upstream == nil
        await source.resumeDownloads()
        if let near {
            // Not awaited: it may ask the server, and the library shouldn't wait to open.
            Task { await source.follow(playing: near.playing, upcoming: near.upcoming) }
        }
        await refresh()
        return source
    }

    /// Stops fetching and forgets the open library, as on sign-out or leaving the demo.
    public func close() async {
        await source?.cancel()
        source = nil
        store = nil
        server = nil
        near = nil
        usage = 0
        cacheUsage = 0
        downloadUsage = 0
        downloads = []
        availability = OfflineAvailability()
    }

    /// Follows the queue: keeps the playing track and fetches the ones queued next, so they
    /// play from disk, and stops fetching tracks the listener moved past (#186).
    public func follow(playing: String?, upcoming: [String]) async {
        near = (playing, upcoming)
        await source?.follow(playing: playing, upcoming: upcoming)
    }

    /// The tracks of an album on disk, in its order, for playing it offline.
    public func tracks(album id: String) async -> [TrackInfo] {
        await store?.tracks(album: id).map(\.info) ?? []
    }

    // MARK: Downloads

    /// The download of `album`, if it has one.
    public func status(album id: String) -> DownloadStatus? {
        downloads.first { $0.id == id }
    }

    /// Downloads an album, `tracks` being all of its tracks in order (#23).
    public func download(album id: String, title: String, artist: String, tracks: [TrackInfo]) async {
        guard let source, !tracks.isEmpty else { return }
        let album = DownloadedAlbum(
            albumID: id, title: title, artist: artist, tracks: tracks.map(StoredTrack.init),
            added: Date())
        do {
            try await source.download(album)
        } catch {
            log("Couldn't save a download: \(error)")
        }
        await refresh()
    }

    /// Cancels a download under way, or removes a finished one, with its files.
    public func removeDownload(album id: String) async {
        do {
            try await source?.removeDownload(album: id)
        } catch {
            log("Couldn't remove a download: \(error)")
        }
        await refresh()
    }

    /// Removes every download of the open library.
    public func removeAllDownloads() async {
        for status in downloads { await removeDownload(album: status.id) }
    }

    // MARK: Storage

    public func setLimit(_ bytes: Int64) async {
        limit = bytes
        AudioCacheLimit.save(bytes)
        do {
            try await store?.setLimit(bytes)
        } catch {
            log("Couldn't apply the audio limit: \(error)")
        }
        await refresh()
    }

    /// Removes the open library's cached audio, but the downloads and the tracks that may be
    /// playing.
    public func removeAll() async {
        do {
            try await store?.removeAll()
        } catch {
            log("Couldn't remove the audio on disk: \(error)")
        }
        await refresh()
    }

    /// Reads the store's size, albums and downloads again.
    public func refresh() async {
        guard let store else { return }
        usage = await store.usage
        downloadUsage = await store.downloadUsage
        cacheUsage = usage - downloadUsage
        availability.albumsOnDisk = await store.albums
        let active = await source?.activeDownloads ?? []
        var statuses: [DownloadStatus] = []
        for album in await store.downloads {
            let missing = await store.missing(album: album.albumID).count
            statuses.append(
                DownloadStatus(
                    album: album, onDisk: album.tracks.count - missing,
                    bytes: await store.bytes(album: album.albumID),
                    isActive: active.contains(album.albumID)))
        }
        downloads = statuses
    }
}
