import BSidesDemo
import Foundation
import Synchronization
import Testing

@testable import BSidesKit

/// #23: albums downloaded for offline, on the same store as the audio cache (#128).
@Suite("Downloads")
struct DownloadsTests {
    typealias FakeFetcher = AudioCacheTests.FakeFetcher
    typealias CountingSource = AudioCacheTests.CountingSource

    /// A fetcher that takes ten seconds, unless it's cancelled first.
    struct SlowFetcher: AudioFetcher {
        func fetch(_ request: URLRequest, to destination: URL) async throws {
            try await Task.sleep(for: .seconds(10))
        }
    }

    let folder = FileManager.default.temporaryDirectory
        .appending(path: "bsides-downloads-\(UUID().uuidString)", directoryHint: .isDirectory)

    func makeStore(limit: Int64 = 1_000_000) throws -> AudioStore {
        try AudioStore(directory: folder, limit: limit)
    }

    func track(_ key: String, album: String = "album-1", number: Int? = nil) -> StoredTrack {
        StoredTrack(
            ratingKey: key, title: "Track \(key)", artist: "The Paper Lanterns", album: "Night Ferry",
            albumID: album, duration: 200, trackNumber: number)
    }

    func album(_ id: String = "album-1", keys: [String]) -> DownloadedAlbum {
        DownloadedAlbum(
            albumID: id, title: "Night Ferry", artist: "The Paper Lanterns",
            tracks: keys.enumerated().map { track($1, album: id, number: $0 + 1) },
            added: Date(timeIntervalSinceReferenceDate: 0))
    }

    func file(_ size: Int) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "bsides-\(UUID().uuidString).flac")
        try Data(repeating: 1, count: size).write(to: url)
        return url
    }

    func source(_ store: AudioStore, upstream: (any TrackSource)?, fetcher: any AudioFetcher = FakeFetcher())
        -> CachingTrackSource
    {
        CachingTrackSource(
            store: store, upstream: upstream, fetcher: FakeFetcher(), downloadFetcher: fetcher,
            catalog: TrackCatalog(), log: { _ in })
    }

    // MARK: The manifest

    @Test("A version 1 manifest migrates to version 2, keeping its files, with the original kept aside")
    func migratesVersion1() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(
            at: folder.appending(path: "files"), withIntermediateDirectories: true)
        try Data(repeating: 1, count: 300).write(to: folder.appending(path: "files/101.flac"))
        let v1 = #"""
            {"schemaVersion":1,"entries":{"101":{"track":{"ratingKey":"101","title":"Lantern Song",
            "artist":"The Paper Lanterns","album":"Night Ferry","albumID":"album-1","duration":200,
            "trackNumber":1},"file":"files/101.flac","bytes":300,"added":800000000,"lastUsed":800000000}}}
            """#
        try Data(v1.utf8).write(to: folder.appending(path: "manifest.json"))

        let store = try makeStore()
        #expect(await store.file(for: "101") == folder.appending(path: "files/101.flac"))
        #expect(await store.downloads.isEmpty)
        let json = try String(contentsOf: folder.appending(path: "manifest.json"), encoding: .utf8)
        #expect(json.contains(#""schemaVersion":2"#))
        #expect(FileManager.default.fileExists(
            atPath: folder.appending(path: "manifest.v1.json").path(percentEncoded: false)))
    }

    // MARK: Pinned

    @Test("Downloaded tracks are never evicted, and the limit counts only the cache")
    func downloadsPinned() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try makeStore(limit: 1_500)
        try await store.addDownload(album(keys: ["d1", "d2"]))
        try await store.add(track("d1"), from: file(1_000), fileExtension: "flac")
        try await store.add(track("d2"), from: file(1_000), fileExtension: "flac")
        try await store.add(track("c1", album: "other"), from: file(1_000), fileExtension: "flac")
        for key in ["x", "y", "z"] { await store.touch(key) }
        try await store.add(track("c2", album: "other"), from: file(1_000), fileExtension: "flac")

        #expect(await store.contains("d1"))
        #expect(await store.contains("d2"))
        #expect(await !store.contains("c1"))
        #expect(await store.downloadUsage == 2_000)
        #expect(await store.cacheUsage == 1_000)
    }

    @Test("Removing the cache keeps the downloads")
    func removeCacheKeepsDownloads() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try makeStore()
        try await store.addDownload(album(keys: ["d1"]))
        try await store.add(track("d1"), from: file(100), fileExtension: "flac")
        try await store.add(track("c1", album: "other"), from: file(100), fileExtension: "flac")
        for key in ["x", "y", "z"] { await store.touch(key) }
        try await store.removeAll()
        #expect(await store.contains("d1"))
        #expect(await !store.contains("c1"))
    }

    // MARK: Downloading

    @Test("Downloading an album fetches all its tracks from a fake server and plays them offline")
    func downloadsAlbum() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try makeStore()
        let server = CountingSource()
        let fetcher = FakeFetcher(size: 2_000)
        let online = source(store, upstream: server, fetcher: fetcher)
        try await online.download(album(keys: ["1", "2", "3"]))
        await online.finishFetching()

        #expect(fetcher.count == 3)
        #expect(await store.missing(album: "album-1").isEmpty)
        #expect(await store.bytes(album: "album-1") == 6_000)
        // Nothing was left behind in the inbox.
        let inbox = try FileManager.default.contentsOfDirectory(atPath: store.inboxFolder.path(percentEncoded: false))
        #expect(inbox.isEmpty)

        let offline = source(store, upstream: nil)
        #expect(try await offline.track(for: "2").streamURL.isFileURL)
    }

    @Test("A download asked for offline waits, and is fetched once the server answers")
    func downloadWaitsForServer() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try makeStore()
        let fetcher = FakeFetcher()
        let offline = source(store, upstream: nil, fetcher: fetcher)
        try await offline.download(album(keys: ["1", "2"]))
        await offline.finishFetching()
        #expect(fetcher.count == 0)
        #expect(await store.missing(album: "album-1").count == 2)

        // Relaunched, the download is still there, and the server answers.
        let reopened = try makeStore()
        let online = source(reopened, upstream: CountingSource(), fetcher: fetcher)
        await online.resumeDownloads()
        await online.finishFetching()
        #expect(fetcher.count == 2)
        #expect(await reopened.missing(album: "album-1").isEmpty)
    }

    @Test("Cancelling a download stops it and removes what it fetched")
    func cancelDownload() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try makeStore()
        try await store.add(track("1"), from: file(100), fileExtension: "flac")
        let online = source(store, upstream: CountingSource(), fetcher: SlowFetcher())
        try await online.download(album(keys: ["1", "2"]))
        #expect(await online.activeDownloads == ["album-1"])

        let started = ContinuousClock.now
        try await online.removeDownload(album: "album-1")
        await online.finishFetching()
        #expect(ContinuousClock.now - started < .seconds(5))
        #expect(await store.downloads.isEmpty)
        #expect(await !store.contains("1"))
        #expect(await online.activeDownloads.isEmpty)
    }

    @Test("A file a background download left in the inbox is taken in when a download wants it")
    func adoptsInbox() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try makeStore()
        try await store.addDownload(album(keys: ["1"]))
        try Data(repeating: 1, count: 500).write(to: store.inboxFolder.appending(path: "1.flac"))
        try Data(repeating: 1, count: 500).write(to: store.inboxFolder.appending(path: "99.flac"))
        await store.adoptInbox()

        #expect(await store.file(for: "1") != nil)
        #expect(await store.missing(album: "album-1").isEmpty)
        let inbox = try FileManager.default.contentsOfDirectory(atPath: store.inboxFolder.path(percentEncoded: false))
        #expect(inbox.isEmpty)
    }

    @Test("The demo's albums download too, with no network")
    func demoDownloads() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = DemoPlexLibrary()
        let section = try await library.sections()[0].key
        let first = try #require(try await library.albums(section: section, start: 0, size: 1).items.first)
        let tracks = try await library.tracks(album: first.ratingKey).map(TrackInfo.init)
        let catalog = TrackCatalog()
        let demo = DemoTrackSource(library: library, catalog: catalog, folder: folder.appending(path: "demo"))
        let store = try makeStore(limit: 1)
        let online = CachingTrackSource(
            store: store, upstream: demo, fetcher: URLSessionAudioFetcher(), catalog: catalog,
            log: { _ in })
        try await online.download(
            DownloadedAlbum(
                albumID: first.ratingKey, title: first.title, artist: first.parentTitle ?? "",
                tracks: tracks.map(StoredTrack.init), added: .now))
        await online.finishFetching()

        // Over a one-byte limit, and none of it evicted.
        #expect(await store.missing(album: first.ratingKey).isEmpty)
        #expect(await store.albums[first.ratingKey] == tracks.count)
    }

    // MARK: What the app shows

    @MainActor
    @Test("The app's downloads show their progress, size and the storage split")
    func offlineAudioShowsDownloads() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let root = folder
        let offline = OfflineAudio(
            root: root, limit: 1_000_000, fetcher: FakeFetcher(size: 1_000),
            downloadFetcher: FakeFetcher(size: 1_000), log: { _ in })
        let source = try #require(
            await offline.open(server: "m1", upstream: CountingSource(), catalog: TrackCatalog()))
        let infos = ["1", "2"].map { track($0).info }
        await offline.download(album: "album-1", title: "Night Ferry", artist: "The Paper Lanterns", tracks: infos)
        await source.finishFetching()
        await offline.refresh()

        let status = try #require(offline.status(album: "album-1"))
        #expect(status.isComplete)
        #expect(status.bytes == 2_000)
        #expect(offline.downloadUsage == 2_000)
        #expect(offline.cacheUsage == 0)
        #expect(offline.availability.albumsOnDisk["album-1"] == 2)

        await offline.removeDownload(album: "album-1")
        #expect(offline.downloads.isEmpty)
        #expect(offline.usage == 0)
    }

    @Test("A download's line says its size when done, and how far it got before")
    func statusSummary() {
        let downloaded = album(keys: ["1", "2", "3"])
        #expect(DownloadStatus(album: downloaded, onDisk: 3, bytes: 0, isActive: false).summary(bytes: "9 MB") == "3 tracks · 9 MB")
        #expect(DownloadStatus(album: downloaded, onDisk: 1, bytes: 0, isActive: true).summary(bytes: "") == "Downloading 1 of 3")
        #expect(DownloadStatus(album: downloaded, onDisk: 1, bytes: 0, isActive: false).summary(bytes: "") == "1 of 3 · waiting for the server")
        #expect(DownloadStatus(album: downloaded, onDisk: 1, bytes: 0, isActive: false).fraction == 1.0 / 3)
    }
}
