import Foundation
import Synchronization
import Testing

@testable import BSidesKit

/// #186: the cache's fetches never crowd the player's stream: one at a time, the playing track's
/// first, none for tracks the queue moved past, and later, not at once, after a failure.
@Suite("Cache fetches")
struct CacheFetchTests {
    typealias CountingSource = AudioCacheTests.CountingSource

    /// A fetcher whose fetches wait until the test lets them finish, fail or be cancelled, and
    /// which counts how many ran at once. No network.
    final class GatedFetcher: AudioFetcher {
        struct State {
            var started: [String] = []
            var running = 0
            var most = 0
            var cancelled: [String] = []
            var gates: [String: CheckedContinuation<Void, any Error>] = [:]
            /// Items cancelled before their gate was set up.
            var cancelledEarly: Set<String> = []
        }

        let state = Mutex(State())

        /// `CountingSource` serves `/library/parts/<item>/1/file.flac`.
        static func item(_ url: URL?) -> String { url?.pathComponents[3] ?? "" }

        func fetch(_ request: URLRequest, to destination: URL) async throws {
            let item = Self.item(request.url)
            state.withLock {
                $0.started.append(item)
                $0.running += 1
                $0.most = max($0.most, $0.running)
            }
            defer { state.withLock { $0.running -= 1 } }
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (gate: CheckedContinuation<Void, any Error>) in
                    state.withLock {
                        if $0.cancelledEarly.remove(item) != nil {
                            gate.resume(throwing: CancellationError())
                        } else {
                            $0.gates[item] = gate
                        }
                    }
                }
            } onCancel: {
                state.withLock {
                    $0.cancelled.append(item)
                    if let gate = $0.gates.removeValue(forKey: item) {
                        gate.resume(throwing: CancellationError())
                    } else {
                        $0.cancelledEarly.insert(item)
                    }
                }
            }
            try Data(repeating: 7, count: 100).write(to: destination)
        }

        /// Lets `item`'s fetch finish, once it has started.
        func release(_ item: String) async throws {
            try await waitUntil { self.state.withLock { $0.gates[item] != nil } }
            state.withLock { $0.gates.removeValue(forKey: item)?.resume() }
        }

        var started: [String] { state.withLock { $0.started } }
        var cancelled: [String] { state.withLock { $0.cancelled } }
        var most: Int { state.withLock { $0.most } }
    }

    /// A fetcher that fails with `status` the first `failures` times, then writes the file.
    final class FlakyFetcher: AudioFetcher {
        let left: Mutex<Int>
        let status: Int

        init(failures: Int, status: Int = 503) {
            left = Mutex(failures)
            self.status = status
        }

        func fetch(_ request: URLRequest, to destination: URL) async throws {
            let fails = left.withLock { left in
                defer { left -= 1 }
                return left > 0
            }
            if fails { throw AudioFetchError.status(status) }
            try Data(repeating: 7, count: 100).write(to: destination)
        }
    }

    struct Timeout: Error {}

    /// Waits, two seconds at most, until `condition` holds.
    static func waitUntil(_ condition: @Sendable () async -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(2)
        while await !condition() {
            guard ContinuousClock.now < deadline else { throw Timeout() }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    func waitUntil(_ condition: @Sendable () async -> Bool) async throws {
        try await Self.waitUntil(condition)
    }

    let folder = FileManager.default.temporaryDirectory
        .appending(path: "bsides-fetches-\(UUID().uuidString)", directoryHint: .isDirectory)

    func makeStore() throws -> AudioStore {
        try AudioStore(directory: folder, limit: 1_000_000)
    }

    func album(_ id: String, keys: [String]) -> DownloadedAlbum {
        DownloadedAlbum(
            albumID: id, title: "Night Ferry", artist: "The Paper Lanterns",
            tracks: keys.enumerated().map {
                StoredTrack(
                    ratingKey: $1, title: "Track \($1)", artist: "The Paper Lanterns",
                    album: "Night Ferry", albumID: id, duration: 200, trackNumber: $0 + 1)
            },
            added: Date(timeIntervalSinceReferenceDate: 0))
    }

    @Test("The cache fetches one file at a time")
    func oneFetchAtATime() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let fetcher = GatedFetcher()
        let store = try makeStore()
        let source = CachingTrackSource(
            store: store, upstream: CountingSource(), fetcher: fetcher, catalog: TrackCatalog(),
            log: { _ in })
        for item in ["1", "2", "3"] { _ = try await source.track(for: item) }
        try await waitUntil { fetcher.started == ["1"] }
        #expect(await source.waitingItems == ["2", "3"])

        for item in ["1", "2", "3"] { try await fetcher.release(item) }
        await source.finishFetching()
        #expect(fetcher.started == ["1", "2", "3"])
        #expect(fetcher.most == 1)
        for item in ["1", "2", "3"] { #expect(await store.contains(item)) }
    }

    @Test("The next tracks are fetched only after the playing track's copy is done")
    func prefetchWaitsForPlaying() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let fetcher = GatedFetcher()
        let store = try makeStore()
        let source = CachingTrackSource(
            store: store, upstream: CountingSource(), fetcher: fetcher, catalog: TrackCatalog(),
            log: { _ in })
        await source.follow(playing: "1", upcoming: ["2", "3", "4"])
        // The player asks for the next track too, to preload it.
        _ = try await source.track(for: "2")
        try await waitUntil { fetcher.started == ["1"] }
        try await Task.sleep(for: .milliseconds(50))
        #expect(fetcher.started == ["1"])
        #expect(await source.waitingItems == ["2", "3"])

        try await fetcher.release("1")
        try await waitUntil { fetcher.started == ["1", "2"] }
        try await fetcher.release("2")
        try await fetcher.release("3")
        await source.finishFetching()
        #expect(fetcher.started == ["1", "2", "3"])
        #expect(fetcher.most == 1)
        #expect(await !store.contains("4"))
    }

    @Test("Skipping cancels the fetches of tracks no longer playing or next")
    func skipCancelsFarFetches() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let fetcher = GatedFetcher()
        let store = try makeStore()
        let source = CachingTrackSource(
            store: store, upstream: CountingSource(), fetcher: fetcher, catalog: TrackCatalog(),
            log: { _ in })
        await source.follow(playing: "1", upcoming: ["2", "3"])
        try await waitUntil { fetcher.started == ["1"] }

        // The listener jumps elsewhere in the queue.
        await source.follow(playing: "5", upcoming: ["6", "7"])
        try await waitUntil { fetcher.started == ["1", "5"] }
        #expect(fetcher.cancelled == ["1"])
        #expect(await source.waitingItems == ["6", "7"])
        for item in ["5", "6", "7"] { try await fetcher.release(item) }
        await source.finishFetching()

        #expect(fetcher.started == ["1", "5", "6", "7"])
        for item in ["1", "2", "3"] { #expect(await !store.contains(item)) }
        // Nothing half-fetched is left behind.
        let partial = (try? FileManager.default.contentsOfDirectory(
            atPath: store.partialFolder.path(percentEncoded: false))) ?? []
        #expect(partial.isEmpty)
    }

    @Test("Skipping to the next track keeps the fetches it still needs")
    func skipToNextKeepsNear() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let fetcher = GatedFetcher()
        let source = CachingTrackSource(
            store: try makeStore(), upstream: CountingSource(), fetcher: fetcher,
            catalog: TrackCatalog(), log: { _ in })
        await source.follow(playing: "1", upcoming: ["2", "3"])
        try await waitUntil { fetcher.started == ["1"] }
        await source.follow(playing: "2", upcoming: ["3", "4"])
        try await waitUntil { fetcher.started == ["1", "2"] }
        #expect(await source.waitingItems == ["3", "4"])
        for item in ["2", "3", "4"] { try await fetcher.release(item) }
        await source.finishFetching()
        #expect(fetcher.started == ["1", "2", "3", "4"])
    }

    @Test("Downloads aren't cancelled by skips")
    func downloadsSurviveSkips() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let downloads = GatedFetcher()
        let store = try makeStore()
        let source = CachingTrackSource(
            store: store, upstream: CountingSource(), fetcher: AudioCacheTests.FakeFetcher(),
            downloadFetcher: downloads, catalog: TrackCatalog(), log: { _ in })
        try await source.download(album("album-1", keys: ["d1", "d2"]))
        try await waitUntil { downloads.started == ["d1"] }

        await source.follow(playing: "x", upcoming: ["y"])
        await source.follow(playing: "z", upcoming: [])
        try await downloads.release("d1")
        try await downloads.release("d2")
        await source.finishFetching()

        #expect(downloads.cancelled.isEmpty)
        #expect(await store.missing(album: "album-1").isEmpty)
    }

    @Test("Downloads fetch one track at a time, across albums too")
    func downloadsOneAtATime() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let downloads = GatedFetcher()
        let store = try makeStore()
        let source = CachingTrackSource(
            store: store, upstream: CountingSource(), fetcher: AudioCacheTests.FakeFetcher(),
            downloadFetcher: downloads, catalog: TrackCatalog(), log: { _ in })
        try await source.download(album("album-1", keys: ["a1", "a2"]))
        try await source.download(album("album-2", keys: ["b1"]))
        try await waitUntil { downloads.started == ["a1"] }
        #expect(await source.activeDownloads == ["album-1", "album-2"])
        for item in ["a1", "a2", "b1"] { try await downloads.release(item) }
        await source.finishFetching()

        #expect(downloads.started == ["a1", "a2", "b1"])
        #expect(downloads.most == 1)
        #expect(await source.activeDownloads.isEmpty)
    }

    @Test("A failed fetch is tried again after a back-off, and a 503 isn't logged as an error")
    func retriesAfterBackOff() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let lines = Mutex<[String]>([])
        let waits = Mutex<[Duration]>([])
        let store = try makeStore()
        let source = CachingTrackSource(
            store: store, upstream: CountingSource(), fetcher: FlakyFetcher(failures: 2),
            catalog: TrackCatalog(), log: { line in lines.withLock { $0.append(line) } },
            sleep: { delay in waits.withLock { $0.append(delay) } })
        _ = try await source.track(for: "1")
        await source.finishFetching()

        #expect(await store.contains("1"))
        #expect(waits.withLock { $0 } == [.seconds(15), .seconds(30)])
        #expect(lines.withLock { $0 }.isEmpty)
    }

    @Test("A server that stays busy is given up on for now, still not at error level")
    func busyServerNotAnError() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let lines = Mutex<[String]>([])
        let store = try makeStore()
        let source = CachingTrackSource(
            store: store, upstream: CountingSource(), fetcher: FlakyFetcher(failures: 100),
            catalog: TrackCatalog(), log: { line in lines.withLock { $0.append(line) } },
            sleep: { _ in })
        _ = try await source.track(for: "1")
        await source.finishFetching()
        #expect(await !store.contains("1"))
        #expect(lines.withLock { $0 }.isEmpty)
    }

    @Test("The back-off doubles from fifteen seconds, up to ten minutes")
    func backOffGrows() {
        #expect(CachingTrackSource.retryDelay(after: 1) == .seconds(15))
        #expect(CachingTrackSource.retryDelay(after: 2) == .seconds(30))
        #expect(CachingTrackSource.retryDelay(after: 3) == .seconds(60))
        #expect(CachingTrackSource.retryDelay(after: 30) == .seconds(600))
    }

    @Test("Busy and lost-connection errors are transient; others aren't")
    func transientErrors() {
        #expect(CachingTrackSource.isTransient(AudioFetchError.status(503)))
        #expect(CachingTrackSource.isTransient(URLError(.networkConnectionLost)))
        #expect(!CachingTrackSource.isTransient(AudioFetchError.status(404)))
        #expect(!CachingTrackSource.isTransient(CocoaError(.fileWriteNoPermission)))
    }
}
