import Foundation
import Testing

@testable import BSidesKit

/// #86: "Go to Current Song" finds the playing album's place on the shelf in every sort. Made-up
/// albums only (AGENTS.md → Demo data only in the repo).
@Suite("Go to the album that plays")
struct ShelfPlayingTests {
    static func day(_ n: Double) -> Date { Date(timeIntervalSince1970: 1_700_000_000 + n * 86_400) }

    static func colours(_ hex: String) -> CoverColors {
        CoverColors(topLeft: hex, topRight: "000000", bottomRight: "000000", bottomLeft: "000000")
    }

    static let library = LoadedLibrary(
        title: "Demo", serverName: nil,
        albums: [
            Album(
                id: "a", title: "Paper Lanterns", titleSort: nil, artistName: "The Quiet Orchard",
                year: 2014, playCount: 2, addedAt: day(1), coverColors: colours("1F45C2")),
            Album(
                id: "b", title: "Night Ferry", artistName: "Harbour Lights", year: 2009, playCount: 9,
                addedAt: day(3), coverColors: colours("C21F1F")),
            Album(id: "c", title: "Low Tide", artistName: "Marrow Bay", year: 2020, addedAt: day(2)),
            Album(
                id: "d", title: "Summer Tapes", artistName: "Various Artists", year: 2001,
                playCount: 5, addedAt: day(4), coverColors: colours("E08A1F")),
        ],
        isDemo: true)

    static func track(album: String, albumID: String?, artist: String) -> PlayableTrack {
        PlayableTrack(
            item: "t1", title: "Opening", artist: artist, album: album, duration: 200,
            streamURL: URL(filePath: "/demo/t1.m4a"), albumID: albumID)
    }

    static let fromA = track(album: "Paper Lanterns", albumID: "a", artist: "The Quiet Orchard")
    static let fromB = track(album: "Night Ferry", albumID: "b", artist: "Harbour Lights")

    @Test(
        "The playing album's place follows the shelf's sort",
        arguments: [
            // A–Z ignores "The": Harbour Lights, Marrow Bay, (The) Quiet Orchard, Various Artists.
            (AlbumOrder.artist, 2, 0),
            // Oldest first: 2001, 2009, 2014, 2020.
            (.year, 2, 1),
            // Newest additions first: d, b, c, a.
            (.dateAdded, 3, 1),
            // Most played first: b 9, d 5, a 2, c 0.
            (.plays, 2, 0),
            // From orange round to red, then no colour: d orange, a blue, b red, c none.
            (.colour, 1, 2),
        ])
    func placeInEverySort(order: AlbumOrder, a: Int, b: Int) throws {
        let sorted = order.sorted(Self.library.albums)
        let atA = try #require(ShelfPlaying(Self.fromA, in: Self.library, order: order))
        #expect(atA.albumID == "a")
        #expect(atA.index == a)
        #expect(sorted[atA.index].id == "a")
        let atB = try #require(ShelfPlaying(Self.fromB, in: Self.library, order: order))
        #expect(atB.index == b)
        #expect(sorted[atB.index].id == "b")
    }

    @Test("Every sort finds the album at the index the shelf shows it", arguments: AlbumOrder.allCases)
    func everySortAgreesWithTheShelf(order: AlbumOrder) throws {
        for album in Self.library.albums {
            let track = Self.track(album: album.title, albumID: album.id, artist: album.artistName ?? "")
            let found = try #require(ShelfPlaying(track, in: Self.library, order: order))
            #expect(order.sorted(Self.library.albums)[found.index].id == album.id)
        }
    }

    @Test("A track that knows only its album's name finds it by title and artist, then by title")
    func findsByName() throws {
        let byName = Self.track(album: "Low Tide", albumID: nil, artist: "Marrow Bay")
        #expect(ShelfPlaying(byName, in: Self.library, order: .artist)?.albumID == "c")
        // A compilation's track names its own artist.
        let compilation = Self.track(album: "Summer Tapes", albumID: nil, artist: "Someone Else")
        #expect(ShelfPlaying(compilation, in: Self.library, order: .artist)?.albumID == "d")
    }

    @Test("Nothing playing, or an album that isn't on the shelf, disables it")
    func unavailable() {
        #expect(ShelfPlaying(nil, in: Self.library, order: .artist) == nil)
        #expect(ShelfPlaying.album(of: nil, in: Self.library) == nil)
        let elsewhere = Self.track(album: "Not Here", albumID: "zz", artist: "Nobody")
        #expect(ShelfPlaying(elsewhere, in: Self.library, order: .year) == nil)
        #expect(ShelfPlaying.album(of: elsewhere, in: Self.library) == nil)
        let empty = LoadedLibrary(title: "Empty", serverName: nil, albums: [], isDemo: true)
        #expect(ShelfPlaying(Self.fromA, in: empty, order: .artist) == nil)
    }

    @Test("The shelf rolls to the album where it is now, if the library changed in between")
    func indexOnTheShelf() {
        #expect(ShelfPlaying.index(of: "b", near: 1, in: ["a", "b", "c"]) == 1)
        #expect(ShelfPlaying.index(of: "b", near: 0, in: ["b", "a", "c"]) == 0)
        #expect(ShelfPlaying.index(of: "b", near: 2, in: ["a", "c", "b"]) == 2)
        #expect(ShelfPlaying.index(of: "b", near: 7, in: ["b"]) == 0)
        #expect(ShelfPlaying.index(of: "z", near: 0, in: ["a", "b"]) == nil)
    }
}
