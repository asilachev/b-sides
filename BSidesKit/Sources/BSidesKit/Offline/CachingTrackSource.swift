import Foundation
import os

/// Plays a track from disk when the store has it, and else streams it and keeps a copy (#128).
///
/// The approach is download-then-play (docs/research.md → Audio cache): a track that isn't on
/// disk streams as before while a second request fetches its whole file into the store, and the
/// tracks queued next are fetched ahead (`follow(playing:upcoming:)`). From then on, replays,
/// skips back and the next track play from disk with no network. A transcoded track (HLS) isn't
/// kept: its playlist and segments aren't one file.
///
/// The stream comes first (#186): the cache fetches one file at a time, the playing track's
/// before the next ones, drops the fetches of tracks the queue moved past, and waits longer after
/// every failure before it tries again. Downloads (#23) go one track at a time beside it, and a
/// skip never stops them.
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
    /// Waits out a back-off; tests pass one that records the wait and returns at once.
    private let sleep: @Sendable (Duration) async throws -> Void

    /// The tracks waiting to be kept, in the order they were asked for.
    private var waiting: [CacheFetch] = []
    /// The one cache fetch under way (#186).
    private var running: (item: String, task: Task<FetchOutcome, Never>)?
    /// Takes the waiting fetches one at a time; `nil` when there's nothing it may take.
    private var worker: Task<Void, Never>?
    /// The playing track and the ones queued next, in that order, once the app follows the
    /// queue; `nil` before, when every waiting fetch may go, oldest first.
    private var near: [String]?
    /// Counts the calls to `follow`, so one that was overtaken while it asked the server stops.
    private var followed = 0
    /// Cache fetches that failed in a row, for the back-off.
    private var failures = 0

    /// The albums waiting to download, the one being fetched first (#23).
    private var downloadQueue: [String] = []
    private var downloading: (id: String, task: Task<Void, Never>)?
    private var downloadWorker: Task<Void, Never>?

    private static let logger = Logger(subsystem: "com.silachev.bsides", category: "playback")

    /// How many tracks after the current one are fetched ahead.
    public static let prefetchCount = 2
    /// How often a track is tried before the cache gives up on it, until it's asked for again.
    static let attempts = 4

    public init(
        store: AudioStore, upstream: (any TrackSource)?, fetcher: any AudioFetcher,
        downloadFetcher: (any AudioFetcher)? = nil,
        catalog: TrackCatalog, log: @escaping @Sendable (String) -> Void = Player.unifiedLog,
        onStored: @escaping @Sendable () -> Void = {},
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.store = store
        self.upstream = upstream
        self.fetcher = fetcher
        self.downloadFetcher = downloadFetcher ?? fetcher
        self.catalog = catalog
        self.logSink = log
        self.onStored = onStored
        self.sleep = sleep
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
        enqueue(track)
        return track
    }

    /// Follows the queue (#186): keeps `playing` and the `upcoming` tracks, the first
    /// `prefetchCount` of them, fetching them in that order, one at a time, so the next tracks
    /// wait for the playing one's copy. Fetches of any other track stop: the listener moved on.
    public func follow(playing: String?, upcoming: [String]) async {
        guard let upstream else { return }
        followed += 1
        let generation = followed
        let wanted = ([playing].compactMap { $0 } + upcoming.prefix(Self.prefetchCount))
        near = wanted
        let dropped = waiting.filter { !wanted.contains($0.track.item) }.map(\.track.item)
        waiting.removeAll { !wanted.contains($0.track.item) }
        if let running, !wanted.contains(running.item) {
            Self.logger.notice("Cache fetch of \(running.item, privacy: .public) stopped: the queue moved on")
            running.task.cancel()
        }
        if !dropped.isEmpty {
            Self.logger.debug("Cache fetches dropped: \(dropped.joined(separator: ", "), privacy: .public)")
        }
        for item in wanted {
            guard !isKnown(item), await !store.contains(item) else { continue }
            let track: PlayableTrack
            do {
                track = try await upstream.track(for: item)
            } catch {
                log("Couldn't prefetch a track: \(error)")
                continue
            }
            // A later call moved the queue while the server answered: it decides now.
            guard generation == followed else { return }
            // The player's own request may have kept it meanwhile.
            guard await !store.contains(item), generation == followed else { continue }
            enqueue(track)
        }
        startWorker()
    }

    /// Stops every fetch and download, such as when the library closes. Downloads resume when
    /// it opens again (`resumeDownloads()`).
    public func cancel() {
        worker?.cancel()
        worker = nil
        running?.task.cancel()
        running = nil
        waiting = []
        downloadWorker?.cancel()
        downloadWorker = nil
        downloading?.task.cancel()
        downloading = nil
        downloadQueue = []
    }

    /// Waits for the fetches and downloads under way. For tests.
    func finishFetching() async {
        while let task = worker ?? downloadWorker {
            await task.value
        }
    }

    /// The track the cache is fetching now, if any. For tests and the debug log.
    var fetchingNow: String? { running?.item }

    /// The tracks waiting for the cache, in order. For tests.
    var waitingItems: [String] { waiting.map(\.track.item) }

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
        downloadQueue.removeAll { $0 == id }
        if downloading?.id == id { downloading?.task.cancel() }
        try await store.removeDownload(album: id)
        onStored()
    }

    /// The albums whose tracks are being fetched now, or wait their turn.
    public var activeDownloads: Set<String> { Set(downloadQueue) }

    private func startDownload(_ id: String) {
        guard !downloadQueue.contains(id), upstream != nil else { return }
        downloadQueue.append(id)
        onStored()
        guard downloadWorker == nil else { return }
        downloadWorker = Task { await self.runDownloads() }
    }

    /// Takes the albums one at a time, so a download fetches one track at a time.
    private func runDownloads() async {
        defer { downloadWorker = nil }
        while !Task.isCancelled, let id = downloadQueue.first {
            let task = Task { await self.runDownload(id) }
            downloading = (id, task)
            await task.value
            downloading = nil
            downloadQueue.removeAll { $0 == id }
            onStored()
        }
    }

    private func runDownload(_ id: String) async {
        guard let upstream else { return }
        for track in await store.missing(album: id) {
            guard !Task.isCancelled else { return }
            if let running, running.item == track.ratingKey {
                // It's being kept as it plays; once on disk, the download pins it.
                _ = await running.task.value
                if await store.contains(track.ratingKey) { continue }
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
                try await downloadFetcher.fetch(playable.streamRequest, to: landing)
                try Task.checkCancellation()
                try await store.add(track, from: landing, fileExtension: ext)
                onStored()
            } catch {
                try? FileManager.default.removeItem(at: landing)
                if error is CancellationError || Task.isCancelled { return }
                if Self.isTransient(error) {
                    // The server is busy: the track waits for `resumeDownloads()`.
                    Self.logger.notice(
                        "Couldn't download track \(track.ratingKey, privacy: .public) now: \(PlexToken.redacting("\(error)"), privacy: .public)")
                } else {
                    log("Couldn't download a track: \(error)")
                }
            }
        }
    }

    /// Whether a stream can be kept: a file, not the transcoder's HLS playlist.
    static func isCacheable(_ url: URL) -> Bool {
        url.pathExtension.lowercased() != "m3u8"
    }

    // MARK: Fetching

    private struct CacheFetch {
        var track: PlayableTrack
        /// The tries that failed so far.
        var failed = 0
    }

    private enum FetchOutcome {
        case kept
        case stopped
        case failed(any Error)
    }

    /// Whether a fetch of `item` waits or runs.
    private func isKnown(_ item: String) -> Bool {
        running?.item == item || waiting.contains { $0.track.item == item }
    }

    private func enqueue(_ track: PlayableTrack) {
        guard Self.isCacheable(track.streamURL), !isKnown(track.item) else { return }
        waiting.append(CacheFetch(track: track))
        startWorker()
    }

    private func startWorker() {
        guard worker == nil, nextFetch() != nil else { return }
        worker = Task { await self.runFetches() }
    }

    /// The waiting fetch to take next: the one nearest the playing track once the app follows
    /// the queue, else the oldest. A track the queue no longer holds waits for `follow` to drop
    /// it.
    private func nextFetch() -> Int? {
        guard let near else { return waiting.indices.first }
        for item in near {
            if let index = waiting.firstIndex(where: { $0.track.item == item }) { return index }
        }
        return nil
    }

    /// Takes the waiting fetches one at a time (#186): two whole-file fetches next to the
    /// player's stream made a Plex server answer 503 and reset the stream.
    private func runFetches() async {
        defer { worker = nil }
        while !Task.isCancelled, let index = nextFetch() {
            var job = waiting.remove(at: index)
            let item = job.track.item
            let task = Task { await self.fetch(job.track) }
            running = (item, task)
            let outcome = await task.value
            running = nil
            switch outcome {
            case .kept:
                failures = 0
            case .stopped:
                continue
            case .failed(let error):
                failures += 1
                job.failed += 1
                let delay = Self.retryDelay(after: failures)
                let line = "Couldn't keep track \(item) on disk (try \(job.failed) of \(Self.attempts)): \(error)"
                if job.failed < Self.attempts {
                    if near?.contains(item) ?? true, !isKnown(item) { waiting.insert(job, at: 0) }
                    // Not a problem yet, so below error level: it's tried again later.
                    Self.logger.notice(
                        "\(PlexToken.redacting(line), privacy: .public); next try in \(delay.components.seconds) s")
                } else if Self.isTransient(error) {
                    Self.logger.notice("\(PlexToken.redacting(line), privacy: .public); giving up for now")
                } else {
                    log(line)
                }
                do {
                    try await sleep(delay)
                } catch {
                    return
                }
            }
        }
    }

    /// How long the cache waits after `failures` fetches failed in a row: 15 s, doubling, at
    /// most ten minutes, so a busy server gets room (#186).
    static func retryDelay(after failures: Int) -> Duration {
        .seconds(min(15 * (1 << min(max(failures - 1, 0), 10)), 600))
    }

    /// Whether `error` is the server or the network being busy or away, which a later try may
    /// get past, not a problem worth an error line (#186).
    static func isTransient(_ error: any Error) -> Bool {
        if case .status(let code) = error as? AudioFetchError {
            return code == 429 || code == 503 || code == 502 || code == 504
        }
        if let url = error as? URLError {
            return [.networkConnectionLost, .timedOut, .notConnectedToInternet, .cannotConnectToHost]
                .contains(url.code)
        }
        return false
    }

    private func fetch(_ track: PlayableTrack) async -> FetchOutcome {
        // A download may have fetched it while it waited.
        if await store.contains(track.item) { return .kept }
        Self.logger.debug(
            "Cache fetch of \(track.item, privacy: .public) started; \(self.waiting.count) waiting")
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
            try await fetcher.fetch(track.streamRequest, to: partial)
            try Task.checkCancellation()
            let entry = try await store.add(stored, from: partial, fileExtension: ext)
            // Not a problem, so at debug level, not through `log`, which reports at error level.
            let usage = await store.usage
            Self.logger.debug(
                "Kept track \(track.item, privacy: .public) on disk, \(entry.bytes) bytes; \(usage) in all")
            onStored()
            return .kept
        } catch {
            try? FileManager.default.removeItem(at: partial)
            if error is CancellationError || Task.isCancelled { return .stopped }
            if let url = error as? URLError, url.code == .cancelled { return .stopped }
            return .failed(error)
        }
    }

    private func log(_ message: String) {
        logSink(PlexToken.redacting(message))
    }
}
