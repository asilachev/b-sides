import Foundation
import os

/// Plays a track from disk when the store has it, and else streams it and keeps a copy (#128).
///
/// The approach is download-then-play (docs/research.md → Audio cache): a track that isn't on
/// disk streams as before while a second request fetches its whole file into the store, and the
/// tracks queued next are fetched ahead (`prefetch`). From then on, replays, skips back and the
/// next track play from disk with no network. A transcoded track (HLS) isn't kept: its playlist
/// and segments aren't one file.
///
/// With no `upstream` (offline: the server can't be reached), only tracks on disk play; the
/// others throw `PlaybackUnavailable.notOnDevice`.
public actor CachingTrackSource: TrackSource {
    public let store: AudioStore
    private let upstream: (any TrackSource)?
    private let fetcher: any AudioFetcher
    private let catalog: TrackCatalog
    private let logSink: @Sendable (String) -> Void
    /// Called after a file lands in the store, so Settings and the shelf show it.
    private let onStored: @Sendable () -> Void
    /// Fetches downloads: on the iPhone a background session, so they go on while the app is
    /// suspended (#23).
    private let downloadFetcher: any AudioFetcher
    private var fetching: [String: Task<Void, Never>] = [:]
    private var downloading: [String: Task<Void, Never>] = [:]

    private static let logger = Logger(subsystem: "com.silachev.bsides", category: "playback")

    /// How many tracks after the current one `prefetch` fetches.
    public static let prefetchCount = 2

    public init(
        store: AudioStore, upstream: (any TrackSource)?, fetcher: any AudioFetcher,
        downloadFetcher: (any AudioFetcher)? = nil,
        catalog: TrackCatalog, log: @escaping @Sendable (String) -> Void = Player.unifiedLog,
        onStored: @escaping @Sendable () -> Void = {}
    ) {
        self.store = store
        self.upstream = upstream
        self.fetcher = fetcher
        self.downloadFetcher = downloadFetcher ?? fetcher
        self.catalog = catalog
        self.logSink = log
        self.onStored = onStored
    }

    /// Whether this source can stream, or only plays what's on disk.
    public nonisolated var isOffline: Bool { upstream == nil }

    public func track(for item: String) async throws -> PlayableTrack {
        await store.touch(item)
        if let url = await store.file(for: item), let entry = await store.entry(for: item) {
            let stored = entry.track
            // Up Next and Now Playing name the track from the catalog (#70).
            if await catalog.info(for: item) == nil { await catalog.remember([stored.info]) }
            return PlayableTrack(
                item: item, title: stored.title, artist: stored.artist, album: stored.album,
                duration: stored.duration, streamURL: url, albumID: stored.albumID)
        }
        guard let upstream else { throw PlaybackUnavailable.notOnDevice }
        let track = try await upstream.track(for: item)
        startFetching(track)
        return track
    }

    /// Fetches the tracks queued next that aren't on disk, so they play from it.
    public func prefetch(_ items: [String]) async {
        guard let upstream else { return }
        for item in items.prefix(Self.prefetchCount) {
            guard fetching[item] == nil, await !store.contains(item) else { continue }
            do {
                startFetching(try await upstream.track(for: item))
            } catch {
                log("Couldn't prefetch a track: \(error)")
            }
        }
    }

    /// Stops every fetch and download, such as when the library closes. Downloads resume when
    /// it opens again (`resumeDownloads()`).
    public func cancel() {
        for task in fetching.values { task.cancel() }
        fetching = [:]
        for task in downloading.values { task.cancel() }
        downloading = [:]
    }

    /// Waits for the fetches and downloads under way. For tests.
    func finishFetching() async {
        while let task = fetching.values.first ?? downloading.values.first {
            await task.value
        }
    }

    // MARK: Downloads

    /// Downloads `album`: it's saved as a download at once, so it survives a relaunch, and its
    /// tracks are fetched one by one, now or, offline, when the server answers (#23).
    public func download(_ album: DownloadedAlbum) async throws {
        try await store.addDownload(album)
        onStored()
        startDownload(album.albumID)
    }

    /// Fetches what the saved downloads still miss, such as after a relaunch or once the server
    /// answers.
    public func resumeDownloads() async {
        await store.adoptInbox()
        for album in await store.downloads where await !store.missing(album: album.albumID).isEmpty {
            startDownload(album.albumID)
        }
    }

    /// Stops a download under way and removes the album's files (#23): Cancel and Remove are
    /// the same to the user.
    public func removeDownload(album id: String) async throws {
        downloading.removeValue(forKey: id)?.cancel()
        try await store.removeDownload(album: id)
        onStored()
    }

    /// The albums whose tracks are being fetched now.
    public var activeDownloads: Set<String> { Set(downloading.keys) }

    private func startDownload(_ id: String) {
        guard downloading[id] == nil, upstream != nil else { return }
        downloading[id] = Task { await self.runDownload(id) }
        onStored()
    }

    private func runDownload(_ id: String) async {
        defer {
            downloading[id] = nil
            onStored()
        }
        guard let upstream else { return }
        for track in await store.missing(album: id) {
            guard !Task.isCancelled else { return }
            if let streaming = fetching[track.ratingKey] {
                // It's being kept as it plays; once on disk, the download pins it.
                await streaming.value
                continue
            }
            let playable: PlayableTrack
            do {
                playable = try await upstream.track(for: track.ratingKey)
            } catch {
                // The server went away: the rest waits for `resumeDownloads()`.
                log("Couldn't download a track: \(error)")
                return
            }
            guard Self.isCacheable(playable.streamURL) else {
                log("Track \(track.ratingKey) is transcoded, so it isn't downloaded (#132)")
                continue
            }
            let ext = playable.streamURL.pathExtension
            let landing = store.inboxFolder.appending(path: "\(AudioStore.safeName(track.ratingKey)).\(ext)")
            do {
                try FileManager.default.createDirectory(
                    at: store.inboxFolder, withIntermediateDirectories: true)
                try? FileManager.default.removeItem(at: landing)
                try await downloadFetcher.fetch(playable.streamURL, to: landing)
                try Task.checkCancellation()
                try await store.add(track, from: landing, fileExtension: ext)
                onStored()
            } catch {
                try? FileManager.default.removeItem(at: landing)
                if error is CancellationError || Task.isCancelled { return }
                log("Couldn't download a track: \(error)")
            }
        }
    }

    /// Whether a stream can be kept: a file, not the transcoder's HLS playlist.
    static func isCacheable(_ url: URL) -> Bool {
        url.pathExtension.lowercased() != "m3u8"
    }

    // MARK: Fetching

    private func startFetching(_ track: PlayableTrack) {
        guard fetching[track.item] == nil, Self.isCacheable(track.streamURL) else { return }
        fetching[track.item] = Task { await self.fetch(track) }
    }

    private func fetch(_ track: PlayableTrack) async {
        defer { fetching[track.item] = nil }
        let stored = await catalog.info(for: track.item).map(StoredTrack.init)
            ?? StoredTrack(
                ratingKey: track.item, title: track.title, artist: track.artist,
                album: track.album, albumID: track.albumID, duration: track.duration,
                trackNumber: nil)
        let ext = track.streamURL.pathExtension
        let partial = store.partialFolder.appending(path: "\(UUID().uuidString).\(ext)")
        do {
            try FileManager.default.createDirectory(
                at: store.partialFolder, withIntermediateDirectories: true)
            try await fetcher.fetch(track.streamURL, to: partial)
            try Task.checkCancellation()
            let entry = try await store.add(stored, from: partial, fileExtension: ext)
            // Not a problem, so at debug level, not through `log`, which reports at error level.
            let usage = await store.usage
            Self.logger.debug(
                "Kept track \(track.item, privacy: .public) on disk, \(entry.bytes) bytes; \(usage) in all")
            onStored()
        } catch {
            try? FileManager.default.removeItem(at: partial)
            if !(error is CancellationError) { log("Couldn't keep a track on disk: \(error)") }
        }
    }

    private func log(_ message: String) {
        logSink(PlexToken.redacting(message))
    }
}
