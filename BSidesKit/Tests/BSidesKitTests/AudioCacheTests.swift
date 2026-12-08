import BSidesDemo
import Foundation
import Synchronization
import Testing

@testable import BSidesKit

/// #128: the audio kept on disk, its limit and eviction, and playing from it with no server.
@Suite("Audio cache")
struct AudioCacheTests {
    /// A fetcher that writes `size` bytes for any URL, and counts what it was asked for. No
    /// network.
    final class FakeFetcher: AudioFetcher {
        let size: Int
        let fetched = Mutex<[URL]>([])
        let failing: Bool

        init(size: Int = 1_000, failing: Bool = false) {
            self.size = size
            self.failing = failing
        }

        let requests = Mutex<[URLRequest]>([])

        func fetch(_ request: URLRequest, to destination: URL) async throws {
            let url = try #require(request.url)
            fetched.withLock { $0.append(url) }
            requests.withLock { $0.append(request) }
            if failing { throw AudioFetchError.status(500) }
            try Data(repeating: 7, count: size).write(to: destination)
        }

        var count: Int { fetched.withLock { $0.count } }
    }

    /// A server's source that counts its calls: each one is a request to the server.
    final class CountingSource: TrackSource {
        let calls = Mutex<[String]>([])
        let transcoded: Set<String>

        init(transcoded: Set<String> = []) {
            self.transcoded = transcoded
        }

        func track(for item: String) async throws -> PlayableTrack {
            calls.withLock { $0.append(item) }
            let path = transcoded.contains(item)
                ? "/music/:/transcode/universal/start.m3u8" : "/library/parts/\(item)/1/file.flac"
            let url = URL(string: "https://192-0-2-1.demo.plex.direct:32400\(path)")!
            return PlayableTrack(
                item: item, title: "Track \(item)", artist: "The Paper Lanterns",
                album: "Night Ferry", duration: 200, streamURL: url,
                streamHeaders: StreamHeaders(token: PlexToken("demo-token-not-real")), albumID: "album-1")
        }

        var count: Int { calls.withLock { $0.count } }
    }

    /// A clock that moves a second on every reading, so every use is later than the last.
    final class TickingClock: Sendable {
        private let current = Mutex(Date(timeIntervalSinceReferenceDate: 800_000_000))
        var now: @Sendable () -> Date {
            { self.current.withLock { $0 += 1; return $0 } }
        }
    }

    let folder = FileManager.default.temporaryDirectory
        .appending(path: "bsides-audio-\(UUID().uuidString)", directoryHint: .isDirectory)

    func makeStore(limit: Int64 = 1_000_000, clock: TickingClock = TickingClock()) throws -> AudioStore {
        try AudioStore(directory: folder, limit: limit, now: clock.now)
    }

    func track(_ key: String, album: String = "album-1", number: Int? = nil) -> StoredTrack {
        StoredTrack(
            ratingKey: key, title: "Track \(key)", artist: "The Paper Lanterns", album: "Night Ferry",
            albumID: album, duration: 200, trackNumber: number)
    }

    /// A file of `size` bytes outside the store, to add.
    func file(_ size: Int) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "bsides-\(UUID().uuidString).flac")
        try Data(repeating: 1, count: size).write(to: url)
        return url
    }

    func entry(_ key: String, bytes: Int64, used: TimeInterval) -> AudioEntry {
        AudioEntry(
            track: track(key), file: "files/\(key).flac", bytes: bytes,
            added: Date(timeIntervalSinceReferenceDate: 0),
            lastUsed: Date(timeIntervalSinceReferenceDate: used))
    }

    // MARK: Eviction

    @Test("Eviction removes the least recently used tracks first, until the rest fit")
    func evictsLeastRecentlyUsed() {
        let entries = [
            entry("new", bytes: 400, used: 30), entry("old", bytes: 400, used: 10),
            entry("middle", bytes: 400, used: 20),
        ]
        #expect(AudioCachePolicy.evictions(entries, limit: 800, protected: []) == ["old"])
        #expect(AudioCachePolicy.evictions(entries, limit: 400, protected: []) == ["old", "middle"])
        #expect(AudioCachePolicy.evictions(entries, limit: 1_200, protected: []).isEmpty)
    }

    @Test("Eviction never removes a protected track, which may be playing")
    func evictionSparesProtected() {
        let entries = [entry("playing", bytes: 400, used: 1), entry("other", bytes: 400, used: 2)]
        #expect(AudioCachePolicy.evictions(entries, limit: 400, protected: ["playing"]) == ["other"])
        #expect(AudioCachePolicy.evictions(entries, limit: 0, protected: ["playing", "other"]).isEmpty)
    }

    // MARK: The store

    @Test("The limit holds: adding past it evicts the least recently used files from disk")
    func limitHolds() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try makeStore(limit: 2_500)
        for key in ["1", "2", "3", "4"] {
            try await store.add(track(key), from: file(1_000), fileExtension: "flac")
        }
        #expect(await store.usage <= 2_500)
        #expect(await store.contains("4"))
        #expect(await store.contains("3"))
        #expect(await !store.contains("1"))
        let files = try FileManager.default.contentsOfDirectory(
            atPath: folder.appending(path: "files").path(percentEncoded: false))
        #expect(files.sorted() == ["3.flac", "4.flac"])
    }

    @Test("Playing a track makes it the last to go")
    func touchKeepsTrack() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try makeStore(limit: 2_500)
        try await store.add(track("1"), from: file(1_000), fileExtension: "flac")
        try await store.add(track("2"), from: file(1_000), fileExtension: "flac")
        await store.touch("1")
        // Other tracks play after it, so it's no longer among the protected ones.
        for key in ["x", "y", "z"] { await store.touch(key) }
        try await store.add(track("3"), from: file(1_000), fileExtension: "flac")

        #expect(await store.contains("1"))
        #expect(await !store.contains("2"))
    }

    @Test("Lowering the limit evicts down to it")
    func lowerLimit() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try makeStore(limit: 10_000)
        for key in ["1", "2", "3"] {
            try await store.add(track(key), from: file(1_000), fileExtension: "flac")
        }
        try await store.setLimit(1_000)
        #expect(await store.usage == 1_000)
        #expect(await store.contains("3"))
    }

    @Test("The manifest keeps relative paths, and a reopened store finds its files")
    func reopens() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try makeStore()
        try await store.add(track("1", number: 2), from: file(500), fileExtension: "FLAC")
        try await store.add(track("2", number: 1), from: file(500), fileExtension: "flac")

        let json = try String(contentsOf: folder.appending(path: "manifest.json"), encoding: .utf8)
        #expect(json.contains(#""schemaVersion":\#(AudioStore.format.version)"#))
        #expect(json.contains(#""file":"files\/1.flac""#))
        #expect(!json.contains(folder.path(percentEncoded: false)))

        let reopened = try makeStore()
        #expect(await reopened.usage == 1_000)
        #expect(await reopened.file(for: "1") == folder.appending(path: "files/1.flac"))
        #expect(await reopened.tracks(album: "album-1").map(\.ratingKey) == ["2", "1"])
        #expect(await reopened.albums == ["album-1": 2])
    }

    @Test("A file that went missing is forgotten, and a file the manifest doesn't know is removed")
    func missingAndStrayFiles() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try makeStore()
        try await store.add(track("1"), from: file(500), fileExtension: "flac")
        try FileManager.default.removeItem(at: folder.appending(path: "files/1.flac"))
        #expect(await store.file(for: "1") == nil)
        #expect(await !store.contains("1"))

        let stray = folder.appending(path: "files/stray.flac")
        try Data([1, 2, 3]).write(to: stray)
        let partial = folder.appending(path: "partial/half.flac")
        try FileManager.default.createDirectory(
            at: partial.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data([1]).write(to: partial)
        _ = try makeStore()
        #expect(!FileManager.default.fileExists(atPath: stray.path(percentEncoded: false)))
        #expect(!FileManager.default.fileExists(atPath: partial.path(percentEncoded: false)))
    }

    @Test("A manifest from a newer version is left alone, not overwritten")
    func newerManifestLeftAlone() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let manifest = folder.appending(path: "manifest.json")
        let newer = Data(#"{"schemaVersion":99,"entries":{}}"#.utf8)
        try newer.write(to: manifest)

        #expect(throws: LibraryStoreError.newerSchema(found: 99, supported: AudioStore.format.version)) {
            try makeStore()
        }
        #expect(try Data(contentsOf: manifest) == newer)
    }

    @Test("Removing everything keeps the tracks that may be playing")
    func removeAllKeepsPlaying() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try makeStore()
        try await store.add(track("1"), from: file(500), fileExtension: "flac")
        try await store.add(track("2"), from: file(500), fileExtension: "flac")
        await store.touch("2")
        try await store.removeAll()
        #expect(await !store.contains("1"))
        #expect(await store.contains("2"))
    }

    // MARK: Playing through the cache

    @Test("A track streams the first time and is kept; replaying it uses no network")
    func replayUsesNoNetwork() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let server = CountingSource()
        let fetcher = FakeFetcher()
        let source = CachingTrackSource(
            store: try makeStore(), upstream: server, fetcher: fetcher, catalog: TrackCatalog(),
            log: { _ in })

        let first = try await source.track(for: "101")
        #expect(first.streamURL.scheme == "https")
        await source.finishFetching()
        #expect(fetcher.count == 1)

        let again = try await source.track(for: "101")
        #expect(again.streamURL.isFileURL)
        #expect(again.title == "Track 101")
        #expect(again.albumID == "album-1")
        #expect(server.count == 1)
        #expect(fetcher.count == 1)
    }

    @Test("A cache fetch and a download send the token in the header, never in the URL")
    func fetchSendsTokenInHeader() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let fetcher = FakeFetcher()
        let downloads = FakeFetcher()
        let store = try makeStore()
        let source = CachingTrackSource(
            store: store, upstream: CountingSource(), fetcher: fetcher, downloadFetcher: downloads,
            catalog: TrackCatalog(), log: { _ in })
        _ = try await source.track(for: "101")
        try await source.download(
            DownloadedAlbum(
                albumID: "album-2", title: "Night Ferry", artist: "The Paper Lanterns",
                tracks: [track("102", album: "album-2")], added: Date()))
        await source.finishFetching()

        let requests = fetcher.requests.withLock { $0 } + downloads.requests.withLock { $0 }
        #expect(requests.count == 2)
        for request in requests {
            #expect(request.url?.absoluteString.contains("demo-token-not-real") == false)
            #expect(request.url?.query() == nil)
            #expect(request.value(forHTTPHeaderField: "X-Plex-Token") == "demo-token-not-real")
        }
        // Played from disk, the track needs no header.
        let again = try await source.track(for: "101")
        #expect(again.streamURL.isFileURL)
        #expect(again.streamHeaders.isEmpty)
    }

    @Test("Offline, tracks on disk play and the others can't")
    func offlinePlaysOnlyWhatIsOnDisk() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try makeStore()
        try await store.add(track("101"), from: file(500), fileExtension: "flac")
        let catalog = TrackCatalog()
        let source = CachingTrackSource(
            store: store, upstream: nil, fetcher: FakeFetcher(), catalog: catalog, log: { _ in })

        #expect(source.isOffline)
        #expect(try await source.track(for: "101").streamURL.isFileURL)
        // Up Next names it from the catalog.
        #expect(await catalog.info(for: "101")?.title == "Track 101")
        await #expect(throws: PlaybackUnavailable.notOnDevice) {
            try await source.track(for: "102")
        }
    }

    @Test("A transcoded stream isn't kept: it isn't one file")
    func transcodeNotKept() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let fetcher = FakeFetcher()
        let source = CachingTrackSource(
            store: try makeStore(), upstream: CountingSource(transcoded: ["7"]), fetcher: fetcher,
            catalog: TrackCatalog(), log: { _ in })
        _ = try await source.track(for: "7")
        await source.finishFetching()
        #expect(fetcher.count == 0)
    }

    @Test("The tracks queued next are fetched ahead, two at most, and once each")
    func prefetchesNext() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let fetcher = FakeFetcher()
        let store = try makeStore()
        let source = CachingTrackSource(
            store: store, upstream: CountingSource(), fetcher: fetcher, catalog: TrackCatalog(),
            log: { _ in })
        await source.follow(playing: nil, upcoming: ["2", "3", "4"])
        await source.finishFetching()
        await source.follow(playing: nil, upcoming: ["2", "3"])
        await source.finishFetching()

        #expect(fetcher.count == 2)
        #expect(await store.contains("2"))
        #expect(await store.contains("3"))
        #expect(await !store.contains("4"))
    }

    @Test("A fetch that keeps failing keeps nothing, stops after its tries and logs no token")
    func failedFetch() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let lines = Mutex<[String]>([])
        let store = try makeStore()
        let fetcher = FakeFetcher(failing: true)
        let source = CachingTrackSource(
            store: store, upstream: CountingSource(), fetcher: fetcher,
            catalog: TrackCatalog(), log: { line in lines.withLock { $0.append(line) } },
            sleep: { _ in })
        _ = try await source.track(for: "1")
        await source.finishFetching()
        #expect(fetcher.count == CachingTrackSource.attempts)
        #expect(lines.withLock { $0 }.count == 1)
        #expect(await store.usage == 0)
        let partial = (try? FileManager.default.contentsOfDirectory(
            atPath: store.partialFolder.path(percentEncoded: false))) ?? []
        #expect(partial.isEmpty)
        #expect(!lines.withLock { $0 }.joined().contains("demo-token-not-real"))
    }

    @Test("The demo's tracks are kept too, with no network, and then play offline")
    func demoKeptAndPlaysOffline() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = DemoPlexLibrary()
        let section = try await library.sections()[0].key
        let album = try #require(try await library.albums(section: section, start: 0, size: 1).items.first)
        let tracks = try await library.tracks(album: album.ratingKey)
        let catalog = TrackCatalog()
        await catalog.remember(tracks.map(TrackInfo.init))
        let demo = DemoTrackSource(
            library: library, catalog: catalog, folder: folder.appending(path: "demo-audio"))
        let store = try makeStore(limit: 100_000_000)
        let online = CachingTrackSource(
            store: store, upstream: demo, fetcher: URLSessionAudioFetcher(), catalog: catalog,
            log: { _ in })
        _ = try await online.track(for: tracks[0].ratingKey)
        await online.finishFetching()
        #expect(await store.albums[album.ratingKey] == 1)

        let offline = CachingTrackSource(
            store: store, upstream: nil, fetcher: FakeFetcher(), catalog: catalog, log: { _ in })
        let played = try await offline.track(for: tracks[0].ratingKey)
        #expect(played.streamURL.path().hasPrefix(folder.appending(path: "files").path()))
        #expect(await store.tracks(album: album.ratingKey).first?.trackNumber == tracks[0].index)
    }

    // MARK: Offline decisions

    @Test("The player opens the demo, the server once it answers, else what's on disk")
    func routes() {
        #expect(PlaybackRoute(isDemo: true, hasConnection: false, serverID: nil) == .demo)
        #expect(PlaybackRoute(isDemo: false, hasConnection: true, serverID: "m1") == .server)
        #expect(PlaybackRoute(isDemo: false, hasConnection: false, serverID: "m1") == .offline(serverID: "m1"))
        #expect(PlaybackRoute(isDemo: false, hasConnection: false, serverID: nil) == .none)
    }

    @Test("Offline, only albums with tracks on disk can play; online, every album can")
    func availability() {
        let disk = ["a1": 3]
        #expect(OfflineAvailability(isOffline: true, albumsOnDisk: disk).canPlay(album: "a1"))
        #expect(!OfflineAvailability(isOffline: true, albumsOnDisk: disk).canPlay(album: "a2"))
        #expect(OfflineAvailability(isOffline: false, albumsOnDisk: disk).canPlay(album: "a2"))
    }

    @Test("The limit is saved in the run's defaults, with a standard one before any choice")
    func limitSaved() throws {
        let defaults = try #require(UserDefaults(suiteName: "bsides-test-\(UUID().uuidString)"))
        #expect(AudioCacheLimit.load(from: defaults) == AudioCacheLimit.standard)
        AudioCacheLimit.save(AudioCacheLimit.choices[0], to: defaults)
        #expect(AudioCacheLimit.load(from: defaults) == AudioCacheLimit.choices[0])
    }
}
