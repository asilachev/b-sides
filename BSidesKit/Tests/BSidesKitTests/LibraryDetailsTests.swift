import BSidesDemo
import Foundation
import Testing

@testable import BSidesKit

/// #126: artists' and albums' details (summaries, tags, similar artists), fetched from Plex,
/// cached on the device and shown offline. Made-up names only (AGENTS.md → Ground rules).
@Suite("Library details")
struct LibraryDetailsTests {
    static let base = DemoServer.local

    /// An artist's own metadata, as `/library/metadata/{key}` answers it, with one tag that
    /// doesn't read (no `tag`), which is left out rather than failing the artist.
    static let artist = """
        {"MediaContainer":{"size":1,"Metadata":[
          {"ratingKey":"251","title":"The Quiet Orchard","titleSort":"Quiet Orchard",
           "summary":"Formed in a coastal town with one venue.","thumb":"/library/metadata/251/thumb/1",
           "addedAt":1681152176,"updatedAt":1715112705,
           "Genre":[{"tag":"Folk"},{"id":4}],"Style":[{"tag":"Chamber folk"}],
           "Mood":[{"tag":"Warm"},{"tag":"Reflective"}],"Country":[{"tag":"Iceland"}],
           "Similar":[{"id":91,"filter":"similar=91","tag":"Harbour Lights"},{"tag":"Paper Comets"}]}
        ]}}
        """

    static let album = """
        {"MediaContainer":{"size":1,"Metadata":[
          {"ratingKey":"265","title":"Paper Lanterns","parentRatingKey":"251",
           "parentTitle":"The Quiet Orchard","studio":"Small Hours","year":2014,
           "summary":"  Recorded over two winters.  ","addedAt":1681152176,"updatedAt":1715112705,
           "Genre":[{"tag":"Folk"}],"Mood":[{"tag":"Dreamy"}],"Collection":[{"tag":"Rainy Days"}]}
        ]}}
        """

    // MARK: Requests

    @Test("An artist's details come from /library/metadata: biography, every tag, similar artists")
    func artistRequest() async throws {
        let network = DemoServer.network()
        let url = Self.base + "/library/metadata/251"
        network.route(url, .json(200, Self.artist))

        let artists = try await PlexServerLibrary(connection: DemoServer.connection(on: network))
            .artists(section: "3", ratingKeys: ["251"])
        let details = LibraryDetails(try #require(artists.first))

        #expect(try PlexServerLibraryTests.last(network, to: url).url?.absoluteString == url)
        #expect(details.kind == .artist)
        #expect(details.summary == "Formed in a coastal town with one venue.")
        #expect(details.genres == ["Folk"] && details.styles == ["Chamber folk"])
        #expect(details.moods == ["Warm", "Reflective"] && details.countries == ["Iceland"])
        #expect(details.similar == ["Harbour Lights", "Paper Comets"])
        #expect(details.updatedAt == Date(plexTime: 1715112705))
        let cached = Artist(try #require(artists.first))
        #expect(cached.countries == ["Iceland"] && cached.moods == ["Warm", "Reflective"])
    }

    @Test("An album's details carry its review, moods and collections")
    func albumRequest() async throws {
        let network = DemoServer.network()
        let url = Self.base + "/library/metadata/265"
        network.route(url, .json(200, Self.album))

        let albums = try await PlexServerLibrary(connection: DemoServer.connection(on: network))
            .albums(section: "3", ratingKeys: ["265"])
        let details = LibraryDetails(try #require(albums.first))

        // Trimmed, and an empty summary reads as none.
        #expect(details.summary == "Recorded over two winters.")
        #expect(details.moods == ["Dreamy"] && details.collections == ["Rainy Days"])
        #expect(details.tags == ["Folk", "Dreamy", "Rainy Days"])
        #expect(LibraryDetails(PlexAlbum(ratingKey: "1", title: "Quiet", summary: " ")).summary == nil)
        #expect(Album(try #require(albums.first)).collections == ["Rainy Days"])
    }

    // MARK: Caching

    static func server() -> FakePlexLibrary {
        FakePlexLibrary(
            artists: [PlexArtist(
                ratingKey: "r1", title: "Made-up Band", updatedAt: 100, summary: "A made-up band.",
                countries: [PlexTag(tag: "Chile")], similar: [PlexTag(tag: "Invented Duo")])],
            albums: [PlexAlbum(
                ratingKey: "a1", title: "Invented Album", parentRatingKey: "r1",
                parentTitle: "Made-up Band", addedAt: 100, updatedAt: 100,
                genres: [PlexTag(tag: "Jazz")], moods: [PlexTag(tag: "Warm")],
                collections: [PlexTag(tag: "Sunday Morning")], summary: "Notes.")])
    }

    @Test("Details are fetched once, cached, and shown offline after a relaunch")
    func cachedAndOffline() async throws {
        let folder = TemporaryDirectory()
        let server = Self.server()
        let sync = LibrarySync(
            library: server, section: FakePlexLibrary.section, store: try LibraryStore(directory: folder.url))
        try await sync.load()

        let details = try #require(try await sync.details(of: "a1"))
        #expect(details.summary == "Notes." && details.collections == ["Sunday Morning"])
        let artist = try #require(try await sync.details(of: "r1"))
        #expect(artist.summary == "A made-up band." && artist.similar == ["Invented Duo"])
        let asked = server.log.count
        _ = try await sync.details(of: "a1")
        #expect(server.log.count == asked, "current details aren't asked for again")

        let offline = LibrarySync(
            library: OfflinePlexLibrary(), section: FakePlexLibrary.section,
            store: try LibraryStore(directory: folder.url))
        #expect(try await offline.details(of: "a1") == details)
        #expect(try await offline.details(of: "r1") == artist)
        #expect(await offline.store.snapshot.artists["r1"]?.countries == ["Chile"])
    }

    @Test("Details older than the item are fetched again; offline the old ones still show")
    func staleDetails() async throws {
        let folder = TemporaryDirectory()
        let server = Self.server()
        let store = try LibraryStore(directory: folder.url)
        let sync = LibrarySync(library: server, section: FakePlexLibrary.section, store: store)
        try await sync.load()
        _ = try await sync.details(of: "a1")

        server.change {
            $0.albums = [PlexAlbum(
                ratingKey: "a1", title: "Invented Album", parentRatingKey: "r1", addedAt: 100,
                updatedAt: 200, summary: "New notes.")]
        }
        try await sync.refresh()
        #expect(await !store.hasCurrentDetails("a1"))
        // The server can't be reached: the old details show.
        server.change { $0.failAfter = $0.calls }
        #expect(try await sync.details(of: "a1")?.summary == "Notes.")
        server.change { $0.failAfter = nil }
        #expect(try await sync.details(of: "a1")?.summary == "New notes.")
        #expect(await store.hasCurrentDetails("a1"))
    }

    @Test("The background fill fetches every item without details, in batches, once")
    func fill() async throws {
        let server = FakePlexLibrary.generated(albums: 250, artists: 20)
        server.change { state in
            state.albums = state.albums.enumerated().map { index, album in
                PlexAlbum(
                    ratingKey: album.ratingKey, title: album.title, parentRatingKey: album.parentRatingKey,
                    parentTitle: album.parentTitle, addedAt: album.addedAt, updatedAt: album.updatedAt,
                    moods: [PlexTag(tag: index % 2 == 0 ? "Warm" : "Restless")])
            }
        }
        let store = LibraryStore()
        let sync = LibrarySync(library: server, section: FakePlexLibrary.section, store: store)
        try await sync.load()

        #expect(try await sync.fillDetails(batchSize: 100) == .init(fetched: 270, retagged: 0))
        #expect(server.log.filter { $0 == "artists by key" }.count == 1)
        #expect(server.log.filter { $0 == "albums by key" }.count == 3)
        #expect(await store.itemsNeedingDetails() == ([], []))
        #expect(await store.snapshot.albums["al1"]?.moods == ["Restless"])
        #expect(try await sync.fillDetails(batchSize: 100).fetched == 0)
    }

    @Test("A key the server no longer knows isn't asked for again until it changes")
    func unknownKey() async throws {
        let server = Self.server()
        let store = LibraryStore()
        let sync = LibrarySync(library: server, section: FakePlexLibrary.section, store: store)
        try await sync.load()
        // Gone from the server between the load and the fill; the next sweep removes it.
        server.change { $0.albums = [] }
        #expect(try await sync.fillDetails().fetched == 2)
        #expect(await store.itemsNeedingDetails() == ([], []))
        #expect(await store.snapshot.albums["a1"]?.moods == ["Warm"], "the list's tags stay")
    }

    @Test("A list keeps the tags the details found while they're current")
    func listKeepsDetailTags() async throws {
        let store = LibraryStore()
        let full = Album(id: "a1", title: "Kept", updatedAt: Date(plexTime: 100), genres: ["Jazz"])
        await store.upsert(albums: [full])
        let details = LibraryDetails(
            id: "a1", kind: .album, genres: ["Jazz", "Soul"], styles: ["Hard bop"],
            moods: ["Warm"], collections: ["Rainy Days"], updatedAt: Date(plexTime: 100))
        // New tags count as a change, so the shelf groups again; the same ones again don't.
        #expect(try await store.storeDetails([details]) == 1)
        #expect(try await store.storeDetails([details]) == 0)
        // A list sends the first genre only and no moods.
        await store.upsert(albums: [full])
        var album = try #require(await store.snapshot.albums["a1"])
        #expect(album.genres == ["Jazz", "Soul"] && album.moods == ["Warm"] && !album.needsDetails)

        // The album changed: the list's own tags count, a kind it left out keeps the old ones
        // until the details come again.
        await store.upsert(albums: [Album(id: "a1", title: "Kept", updatedAt: Date(plexTime: 200), genres: ["Blues"])])
        album = try #require(await store.snapshot.albums["a1"])
        #expect(album.genres == ["Blues"] && album.moods == ["Warm"] && album.needsDetails)
    }

    @Test("Removing an album or an artist removes its details")
    func removal() async throws {
        let folder = TemporaryDirectory()
        let store = try LibraryStore(directory: folder.url)
        await store.upsert(albums: [Album(id: "a1", title: "Gone")])
        try await store.storeDetails([LibraryDetails(id: "a1", kind: .album, summary: "Notes.")])
        let file = folder.url.appending(path: "details/a1.json")
        #expect(FileManager.default.fileExists(atPath: file.path))
        try await store.removeAlbums(["a1"])
        #expect(!FileManager.default.fileExists(atPath: file.path))
        #expect(await store.cachedDetails("a1") == nil)
    }

    @Test("The demo library's artists and albums have details to show")
    func demo() async throws {
        let store = LibraryStore()
        let sync = LibrarySync(library: DemoPlexLibrary(), section: DemoPlexLibrary.musicSection, store: store)
        try await sync.load()
        #expect(try await sync.fillDetails().fetched == 161)
        let artists = await store.snapshot.artists.values.filter { $0.title != "Various Artists" }
        #expect(artists.allSatisfy { !$0.countries.isEmpty })
        let artist = try #require(artists.min { $0.id < $1.id })
        let details = try #require(try await sync.details(of: artist.id))
        #expect(details.similar.count == 5)
        #expect(await store.snapshot.albums.values.contains { !$0.moods.isEmpty })
        #expect(await store.snapshot.albums.values.contains { !$0.collections.isEmpty })
        // Every artist's photo draws, so the artist page never shows a real one.
        let thumb = try #require(artist.thumb)
        #expect(try await !DemoPlexLibrary().cover(thumb, size: 64).isEmpty)
    }

    @Test("The app asks the shown library for details, and the cache answers offline")
    @MainActor
    func connectModel() async throws {
        let model = ConnectModel(
            environment: .init(
                credentials: InMemoryCredentialsStore(), choices: InMemoryLibraryChoiceStore(),
                transport: DemoServer.network(), cacheRoot: nil, demoLibrary: { DemoPlexLibrary() }),
            device: .init(version: "1", kind: "Mac", name: "Test"))
        await model.tryDemo()
        guard case .ready(let loaded) = model.phase else {
            Issue.record("the demo didn't open")
            return
        }
        let album = try #require(loaded.albums.first)
        let details = try #require(await model.details(for: album.id))
        #expect(details.kind == .album)
        #expect(await model.cachedDetails(for: album.id) == details)
        let artistID = try #require(album.artistID)
        #expect(await model.details(for: artistID)?.kind == .artist)
        #expect(loaded.artists[artistID] != nil)
        #expect(await model.details(for: "no such key") == nil)
    }
}
