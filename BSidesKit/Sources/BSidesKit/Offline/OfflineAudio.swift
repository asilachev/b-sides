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

/// The audio on disk for the library that's open, for the player and for Settings (#128): it
/// opens one `AudioStore` per server, wraps the library's source in a `CachingTrackSource`, and
/// shows the store's size and which albums can play offline.
@MainActor
@Observable
public final class OfflineAudio {
    /// The bytes on disk for the open library.
    public private(set) var usage: Int64 = 0
    public private(set) var limit: Int64
    public private(set) var availability = OfflineAvailability()
    /// The source the player plays through; `nil` before a library opens.
    @ObservationIgnored public private(set) var source: CachingTrackSource?

    @ObservationIgnored private let root: URL?
    @ObservationIgnored private let fetcher: any AudioFetcher
    @ObservationIgnored private let log: @Sendable (String) -> Void
    @ObservationIgnored private var server: String?
    @ObservationIgnored private var store: AudioStore?

    /// - Parameters:
    ///   - root: where every server's store lives (`AudioStore.defaultRoot()`); `nil` keeps
    ///     nothing on disk, and every track streams.
    public init(
        root: URL?, limit: Int64, fetcher: any AudioFetcher = URLSessionAudioFetcher(),
        log: @escaping @Sendable (String) -> Void = Player.unifiedLog
    ) {
        self.root = root
        self.limit = limit
        self.fetcher = fetcher
        self.log = log
    }

    /// The source for `server`'s library (`demo` for the demo's): plays what's on disk, and
    /// streams and keeps the rest through `upstream`, or with no `upstream` plays only what's on
    /// disk. `nil` when the store can't open; the caller then plays `upstream` as it is.
    public func open(
        server: String, upstream: (any TrackSource)?, catalog: TrackCatalog
    ) async -> CachingTrackSource? {
        await source?.cancel()
        source = nil
        if self.server != server {
            store = nil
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
            store: store, upstream: upstream, fetcher: fetcher, catalog: catalog, log: log,
            onStored: { [weak self] in Task { @MainActor in await self?.refresh() } })
        self.source = source
        availability.isOffline = upstream == nil
        await refresh()
        return source
    }

    /// Stops fetching and forgets the open library, as on sign-out or leaving the demo.
    public func close() async {
        await source?.cancel()
        source = nil
        store = nil
        server = nil
        usage = 0
        availability = OfflineAvailability()
    }

    /// Fetches the tracks queued next, so they play from disk.
    public func prefetch(_ items: [String]) async {
        await source?.prefetch(items)
    }

    /// The tracks of an album on disk, in its order, for playing it offline.
    public func tracks(album id: String) async -> [TrackInfo] {
        await store?.tracks(album: id).map(\.info) ?? []
    }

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

    /// Removes the open library's audio, but the tracks that may be playing.
    public func removeAll() async {
        do {
            try await store?.removeAll()
        } catch {
            log("Couldn't remove the audio on disk: \(error)")
        }
        await refresh()
    }

    /// Reads the store's size and albums again.
    public func refresh() async {
        guard let store else { return }
        usage = await store.usage
        availability.albumsOnDisk = await store.albums
    }
}
