import BSidesDemo
import Foundation
import Synchronization
import Testing

@testable import BSidesKit

/// docs/plan.md → #7: load the library in pages, cache it, open from the cache, refresh only
/// what changed.
@Suite("Library cache")
struct LibraryCacheTests {
    @Test("The first load pages through artists and albums, reporting progress")
    func firstLoadPagesWithProgress() async throws {
        let store = LibraryStore()
        let reports = Mutex<[LibraryProgress]>([])
        let sync = LibrarySync(
            library: DemoPlexLibrary(), section: DemoPlexLibrary.musicSection, store: store,
            pageSize: 50)
        try await sync.load { progress in reports.withLock { $0.append(progress) } }

        let snapshot = await store.snapshot
        #expect(snapshot.artists.count == 41)
        #expect(snapshot.albums.count == 120)
        #expect(snapshot.isComplete)

        let progress = reports.withLock { $0 }
        let albums = progress.filter { $0.phase == .albums }
        // 41 artists in one page of 50, 120 albums in three.
        #expect(progress.filter { $0.phase == .artists }.map(\.loaded) == [41])
        #expect(albums.map(\.loaded) == [50, 100, 120])
        #expect(albums.allSatisfy { $0.total == 120 })
        #expect(albums.last?.fraction == 1)
        #expect(progress.firstIndex { $0.phase == .albums }! > progress.firstIndex { $0.phase == .artists }!)
    }

    @Test("An interrupted first load resumes where it stopped, not from the start")
    func interruptedLoadResumes() async throws {
        let folder = TemporaryDirectory()
        let server = FakePlexLibrary.generated(albums: 1_000, artists: 50)
        // One artist page, then four album pages, then the network drops.
        server.change { $0.failAfter = 5 }
        let first = LibrarySync(
            library: server, section: FakePlexLibrary.section,
            store: try LibraryStore(directory: folder.url), pageSize: 100)
        await #expect(throws: URLError.self) { try await first.load() }

        // The app relaunches: the cache on disk knows where it stopped.
        let reopened = try LibraryStore(directory: folder.url)
        let saved = await reopened.snapshot
        #expect(saved.checkpoint == LoadCheckpoint(phase: .albums, nextOffset: 400))
        #expect(saved.albums.count == 400)
        #expect(!saved.isComplete)

        server.change { $0.failAfter = nil; $0.log = [] }
        try await LibrarySync(
            library: server, section: FakePlexLibrary.section, store: reopened, pageSize: 100
        ).sync()
        #expect(server.log.first == "albums 400")
        #expect(!server.log.contains("artists 0") && !server.log.contains("albums 0"))
        #expect(await reopened.snapshot.albums.count == 1_000)
        #expect(await reopened.snapshot.isComplete)
    }

    @Test("The shelf opens from the cache with no network")
    func opensFromCacheOffline() async throws {
        let folder = TemporaryDirectory()
        let online = LibrarySync(
            library: DemoPlexLibrary(), section: DemoPlexLibrary.musicSection,
            store: try LibraryStore(directory: folder.url))
        try await online.load()
        let album = try #require(await online.store.albums(sortedBy: .artist).first)
        let tracks = try await online.tracks(album: album.id)

        // Relaunch with the server unreachable.
        let offline = OfflinePlexLibrary()
        let store = try LibraryStore(directory: folder.url)
        let shelf = await store.albums(sortedBy: .artist)
        #expect(shelf.count == 120)
        #expect(shelf.first == album)
        let sync = LibrarySync(library: offline, section: DemoPlexLibrary.musicSection, store: store)
        #expect(try await sync.tracks(album: album.id) == tracks)
        #expect(offline.calls.withLock { $0 } == 0)

        // A refresh that can't reach the server fails, and leaves the cache as it was.
        await #expect(throws: URLError.self) { try await sync.refresh() }
        #expect(await store.snapshot.albums.count == 120)
        #expect(await (try LibraryStore(directory: folder.url)).snapshot.albums.count == 120)
    }

    @Test("A refresh fetches only what changed, and removes what the server deleted")
    func refreshPicksUpChangesAndDeletions() async throws {
        let folder = TemporaryDirectory()
        let server = FakePlexLibrary.generated(albums: 300, artists: 20)
        server.change {
            $0.tracks["al5"] = [PlexTrack.made(id: "t1", album: "al5", title: "First Mix")]
        }
        let sync = LibrarySync(
            library: server, section: FakePlexLibrary.section,
            store: try LibraryStore(directory: folder.url), pageSize: 100)
        try await sync.load()
        #expect(try await sync.tracks(album: "al5").map(\.title) == ["First Mix"])

        // On the server: one album retitled, with new tracks; one deleted; one added.
        server.change { state in
            state.albums[5] = PlexAlbum(
                ratingKey: "al5", title: "Invented Album 5 (Remastered)", parentRatingKey: "ar5",
                parentTitle: "Made-up Artist 5", updatedAt: 5_000)
            state.tracks["al5"] = [PlexTrack.made(id: "t2", album: "al5", title: "Remaster")]
            state.albums.remove(at: 7)
            state.albums.append(
                PlexAlbum(
                    ratingKey: "new", title: "Brand New", parentRatingKey: "ar0",
                    parentTitle: "Made-up Artist 0", addedAt: 5_001, updatedAt: 5_001))
            state.log = []
        }
        try await sync.refresh()

        let albums = await sync.store.snapshot.albums
        #expect(albums.count == 300)
        #expect(albums["al5"]?.title == "Invented Album 5 (Remastered)")
        #expect(albums["al7"] == nil)
        #expect(albums["new"]?.title == "Brand New")
        // It asked from the newest updatedAt it had (album 299's, 1299), not for everything.
        #expect(server.log.contains("albums since 1299 0"))
        #expect(!server.log.contains("albums 0"))
        // The changed album's tracks are fetched again; the old ones are not served.
        #expect(try await sync.tracks(album: "al5").map(\.title) == ["Remaster"])
        // And the refresh is on disk.
        #expect(await (try LibraryStore(directory: folder.url)).snapshot.albums == albums)
    }

    @Test("A refresh fetches by key what the cache missed, and drops deleted artists")
    func sweepFillsGaps() async throws {
        let server = FakePlexLibrary.generated(albums: 30, artists: 5)
        let sync = LibrarySync(library: server, section: FakePlexLibrary.section, store: LibraryStore())
        try await sync.load()
        // An old album the cache never saw, as when a resumed load's pages shifted.
        try await sync.store.removeAlbums(["al3"])
        server.change { $0.artists.removeLast() }

        try await sync.refresh()
        let snapshot = await sync.store.snapshot
        #expect(snapshot.albums["al3"] != nil)
        #expect(snapshot.artists.count == 4)
        #expect(server.log.contains("albums by key"))
    }

    @Test("The demo server answers a refresh: albums updated since a time, keys, albums by key")
    func demoServerRefreshQueries() async throws {
        let demo = DemoPlexLibrary()
        let section = DemoPlexLibrary.musicSection
        let all = demo.allAlbums
        let since = try #require(all.compactMap(\.updatedAt).sorted().dropFirst(100).first)
        let changed = try await demo.albums(section: section, updatedSince: since, start: 0, size: 500)
        #expect(changed.items.count == all.filter { ($0.updatedAt ?? 0) >= since }.count)
        #expect(changed.items.count < all.count)
        #expect(try await demo.ratingKeys(section: section, kind: .album) == all.map(\.ratingKey))
        #expect(try await demo.ratingKeys(section: section, kind: .artist).count == 41)
        // By key comes from the protocol's default, which pages through the whole list.
        let wanted = [all[3].ratingKey, all[77].ratingKey, "missing"]
        #expect(Set(try await demo.albums(section: section, ratingKeys: wanted).map(\.ratingKey)) == Set(wanted.prefix(2)))
    }

    @Test("Signing out removes the cached library, from memory and disk")
    func signOutRemovesCache() async throws {
        let root = TemporaryDirectory()
        let open = root.url.appending(path: "server-7")
        let other = root.url.appending(path: "server-8")
        let sync = LibrarySync(
            library: DemoPlexLibrary(), section: DemoPlexLibrary.musicSection,
            store: try LibraryStore(directory: open))
        try await sync.load()
        let albumID = try #require(await sync.store.snapshot.albums.keys.first)
        _ = try await sync.tracks(album: albumID)
        _ = try LibraryStore(directory: other)

        let account = PlexAccount(
            store: InMemoryCredentialsStore(token: PlexToken(Demo.token)),
            transport: FakePlexTV([.offline]))
        let store = sync.store
        await account.onSignOut {
            try? await store.removeAll()
            try? LibraryStore.removeEveryCache(root: root.url)
        }
        try await account.signOut()

        #expect(await store.snapshot == LibrarySnapshot())
        #expect(await store.cachedTracks(album: albumID, allowStale: true) == nil)
        #expect(!FileManager.default.fileExists(atPath: root.url.path))
        // A sync still running when the user signed out doesn't write the library back.
        try await sync.load()
        try await store.save()
        #expect(await store.snapshot.albums.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: open.appending(path: "library.json").path))
    }

    @Test("The cache survives a round trip to disk")
    func roundTrip() async throws {
        let folder = TemporaryDirectory()
        let sync = LibrarySync(
            library: DemoPlexLibrary(), section: DemoPlexLibrary.musicSection,
            store: try LibraryStore(directory: folder.url))
        try await sync.load()
        let albumID = try #require(await sync.store.snapshot.albums.keys.first)
        let tracks = try await sync.tracks(album: albumID)
        #expect(!tracks.isEmpty)

        let reopened = try LibraryStore(directory: folder.url)
        #expect(await reopened.snapshot == sync.store.snapshot)
        #expect(await reopened.cachedTracks(album: albumID) == tracks)
        let json = try JSONSerialization.jsonObject(
            with: Data(contentsOf: folder.url.appending(path: "library.json"))) as? [String: Any]
        #expect(json?["schemaVersion"] as? Int == LibraryFileFormat.current.version)
        let values = try folder.url.resourceValues(forKeys: [.isExcludedFromBackupKey])
        #expect(values.isExcludedFromBackup == true)
    }
}

/// AGENTS.md → Ground rules: the library cache survives every update. Migrate it; never wipe it.
@Suite("Library cache migration")
struct LibraryMigrationTests {
    /// A format at version 2 whose step from 1 renamed an album's `name` to `title`.
    let renamedTitle = LibraryFileFormat(
        version: 2,
        migrations: [
            LibraryMigration(version: 1) { json in
                var json = json
                var snapshot = json["snapshot"] as? [String: Any] ?? [:]
                var albums = snapshot["albums"] as? [String: [String: Any]] ?? [:]
                for (key, var album) in albums {
                    album["title"] = album.removeValue(forKey: "name")
                    albums[key] = album
                }
                snapshot["albums"] = albums
                json["snapshot"] = snapshot
                return json
            }
        ])

    let version1 = #"""
        {"schemaVersion": 1, "snapshot": {"albums": {"a1": {"id": "a1", "name": "Old Shape", "playCount": 4}}, "syncedAt": 1700000000}}
        """#

    private func write(_ text: String, in folder: URL) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: "library.json")
        try Data(text.utf8).write(to: url)
        return url
    }

    @Test("A cache from an older version is migrated, not wiped, and the original kept")
    func olderVersionMigrates() async throws {
        let folder = TemporaryDirectory()
        let url = try write(version1, in: folder.url)

        let store = try LibraryStore(directory: folder.url, format: renamedTitle)
        let album = try #require(await store.snapshot.albums["a1"])
        #expect(album.title == "Old Shape" && album.playCount == 4)
        #expect(await store.snapshot.isComplete)

        let saved = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        #expect(saved?["schemaVersion"] as? Int == 2)
        let backup = folder.url.appending(path: "library.v1.json")
        #expect(try String(contentsOf: backup, encoding: .utf8) == version1)
    }

    @Test("A record without the fields added later still loads, with them empty")
    func missingFieldsLoadEmpty() async throws {
        let folder = TemporaryDirectory()
        _ = try write(
            #"{"schemaVersion": 1, "snapshot": {"albums": {"a1": {"id": "a1", "title": "Sparse"}}}}"#,
            in: folder.url)
        let album = try #require(await (try LibraryStore(directory: folder.url)).snapshot.albums["a1"])
        #expect(album.playCount == 0 && album.genres.isEmpty && album.year == nil)
    }

    @Test("A cache from a newer version is left untouched")
    func newerVersionUntouched() async throws {
        let folder = TemporaryDirectory()
        let text = #"{"schemaVersion": 99, "snapshot": {}}"#
        let url = try write(text, in: folder.url)
        #expect(throws: LibraryStoreError.newerSchema(found: 99, supported: LibraryFileFormat.current.version)) {
            try LibraryStore(directory: folder.url)
        }
        #expect(try String(contentsOf: url, encoding: .utf8) == text)
    }

    /// The format as version 2 wrote it, to check the step from 1 on its own.
    let version2Format = LibraryFileFormat(version: 2, migrations: [LibraryFileFormat.stylesArrive])

    @Test("A version 1 cache keeps its albums and loads them again for their styles")
    func version1GetsStyles() async throws {
        let folder = TemporaryDirectory()
        let text = #"""
            {"schemaVersion": 1, "snapshot": {"artists": {"r1": {"id": "r1", "title": "Made-up Band"}}, "albums": {"a1": {"id": "a1", "title": "Kept", "genres": ["Jazz"], "playCount": 3}}, "syncedAt": 1700000000}}
            """#
        _ = try write(text, in: folder.url)
        let store = try LibraryStore(directory: folder.url, format: version2Format)
        let album = try #require(await store.snapshot.albums["a1"])
        #expect(album.title == "Kept" && album.genres == ["Jazz"] && album.playCount == 3)
        #expect(album.styles.isEmpty)
        #expect(await store.snapshot.artists["r1"]?.title == "Made-up Band")
        // Not complete any more: the next sync pages through the albums again.
        #expect(await store.snapshot.checkpoint == LoadCheckpoint(phase: .albums, nextOffset: 0))
        #expect(await !store.snapshot.isComplete)
        #expect(FileManager.default.fileExists(atPath: folder.url.appending(path: "library.v1.json").path))

        // That sync fills the styles in and finishes, keeping what the server didn't change.
        let server = FakePlexLibrary(
            artists: [PlexArtist(ratingKey: "r1", title: "Made-up Band")],
            albums: [PlexAlbum(
                ratingKey: "a1", title: "Kept", parentRatingKey: "r1", viewCount: 3,
                genres: [PlexTag(tag: "Jazz")], styles: [PlexTag(tag: "Cool jazz")])])
        try await LibrarySync(library: server, section: FakePlexLibrary.section, store: store).sync()
        #expect(await store.snapshot.albums["a1"]?.styles == ["Cool jazz"])
        #expect(await store.snapshot.isComplete)
        #expect(!server.log.contains { $0.hasPrefix("artists") })
    }

    static let version2 = #"""
        {"schemaVersion": 2, "snapshot": {"artists": {"r1": {"id": "r1", "title": "Made-up Band", "updatedAt": 100}}, "albums": {"a1": {"id": "a1", "title": "Kept", "artistID": "r1", "genres": ["Jazz"], "styles": ["Cool jazz"], "playCount": 3, "updatedAt": 100}}, "syncedAt": 1700000000}}
        """#

    /// The server behind `version2`, now with moods, collections and countries.
    static func detailedServer() -> FakePlexLibrary {
        FakePlexLibrary(
            artists: [PlexArtist(
                ratingKey: "r1", title: "Made-up Band", updatedAt: 100, countries: [PlexTag(tag: "Chile")])],
            albums: [PlexAlbum(
                ratingKey: "a1", title: "Kept", parentRatingKey: "r1", viewCount: 3, updatedAt: 100,
                genres: [PlexTag(tag: "Jazz")], styles: [PlexTag(tag: "Cool jazz")],
                moods: [PlexTag(tag: "Warm")], collections: [PlexTag(tag: "Rainy Days")],
                summary: "Notes.")])
    }

    @Test("A version 2 cache keeps everything and loads again from the artists for their new tags")
    func version2GetsDetails() async throws {
        let folder = TemporaryDirectory()
        _ = try write(Self.version2, in: folder.url)
        // A version 2 track file passes through as it is.
        try FileManager.default.createDirectory(
            at: folder.url.appending(path: "tracks"), withIntermediateDirectories: true)
        let trackFile = folder.url.appending(path: "tracks/a1.json")
        try Data(#"{"schemaVersion": 2, "albumUpdatedAt": 100, "tracks": [{"id": "t1", "title": "Opening"}]}"#.utf8)
            .write(to: trackFile)

        let store = try LibraryStore(directory: folder.url)
        let album = try #require(await store.snapshot.albums["a1"])
        #expect(album.title == "Kept" && album.styles == ["Cool jazz"] && album.playCount == 3)
        #expect(album.moods.isEmpty && album.collections.isEmpty && album.needsDetails)
        #expect(await store.snapshot.checkpoint == LoadCheckpoint(phase: .artists, nextOffset: 0))
        #expect(FileManager.default.fileExists(atPath: folder.url.appending(path: "library.v2.json").path))
        #expect(await store.cachedTracks(album: "a1")?.map(\.title) == ["Opening"])

        // The next sync fills the tags from the lists; the fill fetches the summaries.
        let server = Self.detailedServer()
        let sync = LibrarySync(library: server, section: FakePlexLibrary.section, store: store)
        try await sync.sync()
        #expect(await store.snapshot.isComplete)
        #expect(await store.snapshot.albums["a1"]?.moods == ["Warm"])
        #expect(await store.snapshot.albums["a1"]?.collections == ["Rainy Days"])
        #expect(await store.snapshot.artists["r1"]?.countries == ["Chile"])
        #expect(try await sync.fillDetails().fetched == 2)
        #expect(await store.cachedDetails("a1")?.summary == "Notes.")
        let saved = try JSONSerialization.jsonObject(
            with: Data(contentsOf: folder.url.appending(path: "library.json"))) as? [String: Any]
        #expect(saved?["schemaVersion"] as? Int == 3)
    }

    @Test("A version 1 cache migrates through version 2 to 3, keeping its albums")
    func version1ToVersion3() async throws {
        let folder = TemporaryDirectory()
        _ = try write(
            #"{"schemaVersion": 1, "snapshot": {"albums": {"a1": {"id": "a1", "title": "Kept", "genres": ["Jazz"], "playCount": 3}}, "syncedAt": 1700000000}}"#,
            in: folder.url)
        let store = try LibraryStore(directory: folder.url)
        #expect(await store.snapshot.albums["a1"]?.playCount == 3)
        // Both steps ran: the load starts again from the artists, which covers the albums too.
        #expect(await store.snapshot.checkpoint == LoadCheckpoint(phase: .artists, nextOffset: 0))
        #expect(FileManager.default.fileExists(atPath: folder.url.appending(path: "library.v1.json").path))
    }

    @Test("A version 2 load that stopped in the artists goes on as it was; an empty cache stays empty")
    func version2MidArtists() async throws {
        let folder = TemporaryDirectory()
        _ = try write(
            #"{"schemaVersion": 2, "snapshot": {"artists": {"r1": {"id": "r1", "title": "Made-up Band"}}, "checkpoint": {"phase": "artists", "nextOffset": 200}}}"#,
            in: folder.url)
        #expect(await (try LibraryStore(directory: folder.url)).snapshot.checkpoint == LoadCheckpoint(phase: .artists, nextOffset: 200))

        let empty = TemporaryDirectory()
        _ = try write(#"{"schemaVersion": 2, "snapshot": {}}"#, in: empty.url)
        #expect(await (try LibraryStore(directory: empty.url)).snapshot.checkpoint == nil)
    }

    @Test("A version 1 load that stopped in the artists goes on as it was")
    func version1MidArtists() async throws {
        let folder = TemporaryDirectory()
        _ = try write(
            #"{"schemaVersion": 1, "snapshot": {"artists": {"r1": {"id": "r1", "title": "Made-up Band"}}, "checkpoint": {"phase": "artists", "nextOffset": 200}}}"#,
            in: folder.url)
        let store = try LibraryStore(directory: folder.url)
        #expect(await store.snapshot.checkpoint == LoadCheckpoint(phase: .artists, nextOffset: 200))
    }

    @Test("A cache that doesn't parse is moved aside, not deleted")
    func unreadableMovedAside() async throws {
        let folder = TemporaryDirectory()
        _ = try write("not json", in: folder.url)
        let store = try LibraryStore(directory: folder.url)
        #expect(await store.snapshot.albums.isEmpty)
        let aside = folder.url.appending(path: "library.unreadable.json")
        #expect(try String(contentsOf: aside, encoding: .utf8) == "not json")
    }
}

/// docs/design.md → The shelf: sorts A–Z, year, date added and plays.
@Suite("Shelf sort orders")
struct AlbumOrderTests {
    let artists = [
        "b": Artist(id: "b", title: "The Bellows", titleSort: "Bellows"),
        "a": Artist(id: "a", title: "Ashen Coast"),
        "t": Artist(id: "t", title: "The Theremins"),
        "e": Artist(id: "e", title: "Émile Okra"),
    ]

    func album(
        _ id: String, artist: String?, year: Int? = nil, added: Int = 0, plays: Int = 0,
        lastPlayed: Int? = nil
    ) -> Album {
        Album(
            id: id, title: "Album \(id)", artistID: artist, artistName: artist.flatMap { artists[$0]?.title },
            year: year, playCount: plays, lastPlayedAt: lastPlayed.map { Date(timeIntervalSince1970: Double($0)) },
            addedAt: Date(timeIntervalSince1970: Double(added)))
    }

    @Test("A–Z goes by artist, ignoring a leading The, then by year")
    func alphabetical() {
        let albums = [
            album("t1", artist: "t", year: 1990),
            album("b2", artist: "b", year: 2001),
            album("b1", artist: "b", year: 1999),
            album("e1", artist: "e"),
            album("a1", artist: "a", year: 2010),
            album("x", artist: nil),
        ]
        // Ashen, Bellows (1999, 2001), Émile, Theremins (not under T for "The"), no artist last.
        #expect(AlbumOrder.artist.sorted(albums, artists: artists).map(\.id) == ["a1", "b1", "b2", "e1", "t1", "x"])
    }

    @Test("A–Z ignores a leading The in the album artist's name when the artist isn't cached")
    func alphabeticalWithoutArtistRecord() {
        let albums = [
            Album(id: "1", title: "One", artistName: "The Zebras"),
            Album(id: "2", title: "Two", artistName: "Theory Club"),
            Album(id: "3", title: "Three", artistName: "Yarrow"),
        ]
        #expect(AlbumOrder.artist.sorted(albums).map(\.id) == ["2", "3", "1"])
    }

    @Test("By year goes oldest first, albums without a year last, ties A–Z")
    func byYear() {
        let albums = [
            album("t1", artist: "t", year: 1970),
            album("none", artist: "a"),
            album("a1", artist: "a", year: 1970),
            album("b1", artist: "b", year: 1965),
        ]
        #expect(AlbumOrder.year.sorted(albums, artists: artists).map(\.id) == ["b1", "a1", "t1", "none"])
    }

    @Test("By date added goes newest first")
    func byDateAdded() {
        let albums = [album("old", artist: "a", added: 10), album("new", artist: "b", added: 30), album("mid", artist: "t", added: 20)]
        #expect(AlbumOrder.dateAdded.sorted(albums, artists: artists).map(\.id) == ["new", "mid", "old"])
    }

    @Test("By plays goes most played first; ties go to the one played last")
    func byPlays() {
        let albums = [
            album("few", artist: "a", plays: 1),
            album("many", artist: "b", plays: 9, lastPlayed: 100),
            album("manyRecent", artist: "t", plays: 9, lastPlayed: 200),
            album("never", artist: "e"),
        ]
        #expect(AlbumOrder.plays.sorted(albums, artists: artists).map(\.id) == ["manyRecent", "many", "few", "never"])
    }

    @Test("Sorting is the same every time, whatever order the albums come in")
    func stable() {
        let albums = (0..<50).map { album("\($0)", artist: ["a", "b", "t"][$0 % 3], year: 2000 + $0 % 4) }
        for order in AlbumOrder.allCases {
            #expect(order.sorted(albums, artists: artists) == order.sorted(albums.reversed(), artists: artists))
        }
    }
}

/// docs/plan.md → #7: "Handles 10,000 albums: a test with generated data loads and sorts them
/// within a set time."
@Suite("Library at scale")
struct LibraryScaleTests {
    /// The bound: 10,000 albums loaded in pages of 200 into a cache on disk, saved, opened again
    /// and sorted four ways, in under 3 seconds in a debug build. It took 1.0–1.3 s on an
    /// M-series Mac; the margin is for CI's shared runners.
    static let limit = Duration.seconds(3)

    @Test("10,000 albums load, save, reopen and sort within the limit")
    func tenThousandAlbums() async throws {
        let folder = TemporaryDirectory()
        let server = FakePlexLibrary.generated(albums: 10_000, artists: 1_500)
        let clock = ContinuousClock()
        var sorted: [[Album]] = []
        let elapsed = try await clock.measure {
            let sync = LibrarySync(
                library: server, section: FakePlexLibrary.section,
                store: try LibraryStore(directory: folder.url))
            try await sync.load()
            let reopened = try LibraryStore(directory: folder.url)
            for order in AlbumOrder.allCases {
                sorted.append(await reopened.albums(sortedBy: order))
            }
        }
        #expect(sorted.allSatisfy { $0.count == 10_000 })
        #expect(elapsed < Self.limit, "took \(elapsed)")
        print("10,000 albums: \(elapsed)")
    }
}

extension PlexTrack {
    /// A track for the fakes, made through Plex's JSON like a real one.
    static func made(id: String, album: String, title: String) -> PlexTrack {
        let json = #"{"ratingKey":"\#(id)","title":"\#(title)","parentRatingKey":"\#(album)","index":1}"#
        // The JSON above is fixed and valid, so decoding can't fail.
        return try! JSONDecoder().decode(PlexTrack.self, from: Data(json.utf8))
    }
}
