import BSidesDemo
import Foundation
import Testing

@testable import BSidesKit

/// #107: the Mac's Artists and Genres & styles, grouped from the cached albums.
@Suite("Library browse")
struct LibraryBrowseTests {
    static let albums = [
        Album(id: "1", title: "Low Tide", artistID: "r1", artistName: "The Copper Lanterns", trackCount: 9, genres: ["Jazz"], styles: ["Cool jazz"]),
        Album(id: "2", title: "Glass Harbour", artistID: "r1", artistName: "The Copper Lanterns", trackCount: 11, genres: ["jazz", "Soul"], styles: ["Cool Jazz", "Hard bop"]),
        Album(id: "3", title: "Brine", artistID: "r2", artistName: "Aurora Vale", trackCount: nil, genres: ["Ambient"]),
        Album(id: "4", title: "Loose Ends", artistName: "Émile Okra", genres: ["Jazz", "Jazz"]),
        Album(id: "5", title: "Untitled", genres: []),
    ]

    let browse = LibraryBrowse(albums: Self.albums)

    @Test("Artists are grouped by album artist, counted, and sorted as the shelf sorts names")
    func artists() {
        #expect(browse.artists.map(\.name) == ["Aurora Vale", "The Copper Lanterns", "Émile Okra", "Unknown Artist"])
        let lanterns = try! #require(browse.artists.first { $0.id == "r1" })
        #expect(lanterns.albumCount == 2 && lanterns.trackCount == 20)
        // An album without an artist key files under its name.
        #expect(browse.artists.map(\.id).contains("name:Émile Okra"))
        #expect(LibraryBrowse.albums(Self.albums, by: "r1").map(\.id) == ["1", "2"])
        #expect(LibraryBrowse.albums(Self.albums, by: "name:Émile Okra").map(\.id) == ["4"])
    }

    @Test("Genres and styles are counted once per album, whatever their case")
    func tags() {
        #expect(browse.genres.map(\.name) == ["Ambient", "Jazz", "Soul"])
        #expect(browse.genres.map(\.albumCount) == [1, 3, 1])
        // A tie between spellings goes to the one that sorts first.
        #expect(browse.styles.map(\.name) == ["Cool Jazz", "Hard bop"])
        let jazz = try! #require(browse.genres.first { $0.name == "Jazz" })
        #expect(LibraryBrowse.albums(Self.albums, tagged: jazz).map(\.id) == ["1", "2", "4"])
        let cool = try! #require(browse.styles.first)
        #expect(cool.albumCount == 2)
        #expect(LibraryBrowse.albums(Self.albums, tagged: cool).map(\.id) == ["1", "2"])
        #expect(cool.matches(Self.albums[1]) && !cool.matches(Self.albums[2]))
        // A genre and a style of the same name stay apart.
        #expect(LibraryTag(kind: .genre, name: "Jazz", albumCount: 1).id != LibraryTag(kind: .style, name: "Jazz", albumCount: 1).id)
    }

    @Test("The demo library has artists, genres and styles to browse")
    func demoLibrary() async throws {
        let demo = DemoPlexLibrary()
        let albums = try await demo.albums(section: DemoPlexLibrary.musicSection, start: 0, size: 1_000).items.map(Album.init)
        let browse = LibraryBrowse(albums: albums)
        #expect(browse.artists.count > 30)
        #expect(browse.artists.reduce(0) { $0 + $1.albumCount } == albums.count)
        #expect(browse.genres.count == 8)
        #expect(browse.styles.count > 10)
        #expect(browse.artists.last?.name == "Various Artists")
        // #126: moods, collections, decades and labels to browse too.
        #expect(browse.moods.count == 10)
        #expect(browse.collections.count == 4)
        #expect(browse.labels.count == 5)
        #expect(browse.decades.count >= 5)
    }

    @Test("Compilations file under Various Artists, last in the list")
    func compilations() {
        let albums = [
            Album(id: "1", title: "Sunday Selections", artistID: "va1", artistName: "Various Artists"),
            Album(id: "2", title: "Coastal Mixtape", artistID: "va2", artistName: "various artists"),
            Album(id: "3", title: "Low Tide", artistID: "r1", artistName: "Aurora Vale"),
            Album(id: "4", title: "Zinc", artistID: "r2", artistName: "Zephyr Moths"),
        ]
        let browse = LibraryBrowse(albums: albums)
        #expect(browse.artists.map(\.name) == ["Aurora Vale", "Zephyr Moths", "Various Artists"])
        let various = try! #require(browse.artists.last)
        #expect(various.isVarious && various.albumCount == 2 && various.ratingKey == nil)
        #expect(LibraryBrowse.albums(albums, by: LibraryBrowse.variousID).map(\.id) == ["1", "2"])
        #expect(browse.artists.first?.ratingKey == "r1")
    }

    @Test("Albums group by decade, label, mood and collection")
    func groupings() {
        let albums = [
            Album(id: "1", title: "One", year: 1994, label: "Small Hours", moods: ["Warm", "Dreamy"], collections: ["Rainy Days"]),
            Album(id: "2", title: "Two", year: 1999, label: "small hours", moods: ["warm"]),
            Album(id: "3", title: "Three", year: 2003, label: "Copperline", collections: ["Rainy Days", "Road Trips"]),
            Album(id: "4", title: "Four", year: 1968),
            Album(id: "5", title: "Five"),
        ]
        let browse = LibraryBrowse(albums: albums)
        #expect(browse.decades.map(\.name) == ["1960s", "1990s", "2000s"])
        #expect(browse.decades.map(\.albumCount) == [1, 2, 1])
        #expect(browse.labels.map(\.name) == ["Copperline", "Small Hours"])
        #expect(browse.labels.last?.albumCount == 2)
        #expect(browse.moods.map(\.name) == ["Dreamy", "Warm"])
        #expect(browse.collections.map(\.name) == ["Rainy Days", "Road Trips"])
        let nineties = try! #require(browse.decades.first { $0.name == "1990s" })
        #expect(LibraryBrowse.albums(albums, tagged: nineties).map(\.id) == ["1", "2"])
        #expect(nineties.matches(albums[0]) && !nineties.matches(albums[2]))
        let warm = try! #require(browse.moods.last)
        #expect(LibraryBrowse.albums(albums, tagged: warm).map(\.id) == ["1", "2"])
        #expect(browse.tag(id: warm.id) == warm)
        #expect(browse.tag(id: "nonsense") == nil)
        #expect(LibraryBrowse.decade(0) == nil && LibraryBrowse.decade(2026) == "2020s")
    }

    @Test("Similar artists open only when the library has them")
    func similar() {
        let browse = LibraryBrowse(albums: [
            Album(id: "1", title: "One", artistID: "r1", artistName: "Aurora Vale"),
            Album(id: "2", title: "Two", artistID: "r2", artistName: "Émile Okra"),
        ])
        let similar = browse.similar(["emile okra", "Not In Library", "Émile Okra", ""])
        #expect(similar.map(\.name) == ["emile okra", "Not In Library"])
        #expect(similar.map { $0.artist?.id } == ["r2", nil])
    }

    @Test("A station's tile keeps its covers, and tiles differ")
    func sleeves() {
        let albums = (0..<50).map { Album(id: "a\($0)", title: "Invented \($0)") }
        let one = LibraryBrowse.sleeves(for: "/library/sections/7/stations/1", in: albums, count: 4)
        #expect(one.count == 4 && Set(one.map(\.id)).count == 4)
        #expect(LibraryBrowse.sleeves(for: "/library/sections/7/stations/1", in: albums, count: 4) == one)
        #expect(LibraryBrowse.sleeves(for: "/library/sections/7/stations/2", in: albums, count: 4) != one)
        #expect(LibraryBrowse.sleeves(for: "x", in: Array(albums.prefix(2)), count: 4).count == 2)
        #expect(LibraryBrowse.sleeves(for: "x", in: [], count: 4).isEmpty)
    }

    @Test("10,000 albums group quickly, by artist and by every kind of tag")
    func tenThousandAlbums() {
        let albums = (0..<10_000).map { index in
            Album(
                id: "al\(index)", title: "Invented Album \(index)", artistID: "ar\(index % 1_500)",
                artistName: "Made-up Artist \(index % 1_500)", year: 1950 + index % 76,
                label: "Label \(index % 400)", trackCount: 10,
                genres: ["Genre \(index % 40)"], styles: ["Style \(index % 300)", "Style \(index % 7)"],
                moods: ["Mood \(index % 60)", "Mood \(index % 9)"], collections: index % 3 == 0 ? ["Collection \(index % 20)"] : [])
        }
        let clock = ContinuousClock()
        var browse: LibraryBrowse?
        let elapsed = clock.measure { browse = LibraryBrowse(albums: albums) }
        #expect(browse?.artists.count == 1_500)
        #expect(browse?.styles.count == 300)
        #expect(browse?.moods.count == 60)
        #expect(browse?.labels.count == 400)
        #expect(browse?.collections.count == 20)
        #expect(browse?.decades.count == 8)
        // The margin is for CI's shared runners.
        #expect(elapsed < .seconds(2), "took \(elapsed)")
        print("10,000 albums grouped: \(elapsed)")
    }
}
