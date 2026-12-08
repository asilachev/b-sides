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
    private var fetching: [String: Task<Void, Never>] = [:]

    private static let logger = Logger(subsystem: "com.silachev.bsides", category: "playback")

    /// How many tracks after the current one `prefetch` fetches.
    public static let prefetchCount = 2

    public init(
        store: AudioStore, upstream: (any TrackSource)?, fetcher: any AudioFetcher,
        catalog: TrackCatalog, log: @escaping @Sendable (String) -> Void = Player.unifiedLog,
        onStored: @escaping @Sendable () -> Void = {}
    ) {
        self.store = store
        self.upstream = upstream
        self.fetcher = fetcher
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

    /// Stops every fetch, such as when the library closes.
    public func cancel() {
        for task in fetching.values { task.cancel() }
        fetching = [:]
    }

    /// Waits for the fetches under way. For tests.
    func finishFetching() async {
        while let task = fetching.values.first {
            await task.value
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
