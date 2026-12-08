import Foundation
import Testing

@testable import BSidesKit

/// #149: the work a switch of the Mac window's artist, genre, sort or view needs, done once per
/// change outside the views: the sidebar's groups and their albums, the sorted shelf with its
/// A–Z index, the list's rows and the search field's names.
@Suite("Shelf arrangement")
struct ShelfArrangementTests {
    static let albums = [
        Album(id: "1", title: "Low Tide", artistID: "r1", artistName: "The Copper Lanterns", year: 1999, genres: ["Jazz"], styles: ["Cool jazz"]),
        Album(id: "2", title: "Glass Harbour", artistID: "r2", artistName: "Aurora Vale", year: 1972, genres: ["jazz", "Soul"]),
        Album(id: "3", title: "Brine", artistID: "r1", artistName: "The Copper Lanterns", year: 1985, genres: ["Ambient"], styles: ["Cool Jazz"]),
        Album(id: "4", title: "Night Atlas", artistName: "Émile Okra", genres: ["Jazz"]),
    ]

    @Test("A choice in the sidebar finds the same albums as going through the library")
    func choiceFindsItsAlbums() {
        let browse = LibraryBrowse(albums: Self.albums)
        for artist in browse.artists {
            #expect(browse.albums(of: artist.id) == LibraryBrowse.albums(Self.albums, by: artist.id))
        }
        for tag in browse.genres + browse.styles {
            #expect(browse.albums(of: tag.id) == LibraryBrowse.albums(Self.albums, tagged: tag))
        }
        #expect(browse.albums(of: "genre:jazz").map(\.id) == ["1", "2", "4"])
        #expect(browse.albums(of: "style:cool jazz").map(\.id) == ["1", "3"])
        #expect(browse.albums(of: "nobody").isEmpty)
    }

    @Test("An arrangement holds the order's albums, its index only for A–Z, and rows in step")
    func arrangementFollowsTheOrder() {
        for order in AlbumOrder.allCases {
            let arrangement = ShelfArrangement(Self.albums, order: order)
            #expect(arrangement.albums == order.sorted(Self.albums))
            #expect(arrangement.rows.map(\.id) == arrangement.albums.map(\.id))
            #expect((arrangement.index != nil) == (order == .artist))
            #expect(arrangement.search.count == Self.albums.count)
        }
        let byArtist = ShelfArrangement(Self.albums, order: .artist)
        #expect(byArtist.index == ShelfIndex(albums: byArtist.albums))
    }

    @Test("The search index finds what a search of the names finds")
    func searchIndexMatchesTheNames() {
        let arrangement = ShelfArrangement(Self.albums, order: .artist)
        let names = arrangement.rows.map { (artist: $0.artist, title: $0.title) }
        for query in ["aurora", "copper", "Emile", "night", "atlas", "tide", "rbou", "zzz", " ", ""] {
            #expect(arrangement.search.bestMatch(query) == ShelfSearch.bestMatch(query, in: names), "\(query)")
        }
    }

    // MARK: Speed

    /// The bound for a 10,000-album library: grouping it, finding every artist's and a hundred
    /// tags' albums, arranging the whole shelf in every order and the biggest artist's and tag's
    /// in two, and twenty searches. 1.2–1.6 s in a debug build on a busy M-series Mac; the app does
    /// one piece of it per switch, and in a release build. The margin is for CI's shared runners
    /// (`CI=true`, which GitHub Actions sets), and a slow run is tried again, up to three runs,
    /// passing on the first under the limit: noise rarely repeats three times; a real slowdown
    /// does (#110).
    static let limit = ProcessInfo.processInfo.environment["CI"] == "true" ? Duration.seconds(10) : .seconds(4)

    @Test("Grouping, filtering and sorting 10,000 albums stays within its budget")
    func tenThousandAlbumsWithinBudget() {
        let albums = (0..<10_000).map { index in
            Album(
                id: "al\(index)", title: "Invented Album \(index)", artistID: "ar\(index % 1_500)",
                artistName: "Made-up Artist \(index % 1_500)", year: index % 7 == 0 ? nil : 1960 + index % 60,
                trackCount: 10, playCount: index % 13,
                addedAt: Date(timeIntervalSince1970: Double(1_600_000_000 + index * 3_600)),
                genres: ["Genre \(index % 40)"], styles: ["Style \(index % 300)", "Style \(index % 7)"])
        }
        let clock = ContinuousClock()
        var runs: [Duration] = []
        for _ in 0..<3 {
            var found = 0
            let elapsed = clock.measure {
                let browse = LibraryBrowse(albums: albums)
                for artist in browse.artists {
                    found += browse.albums(of: artist.id).count
                }
                for tag in (browse.genres + browse.styles).prefix(100) {
                    _ = browse.albums(of: tag.id)
                }
                for order in AlbumOrder.allCases {
                    _ = ShelfArrangement(albums, order: order)
                }
                let biggestTag = browse.styles.max { $0.albumCount < $1.albumCount }!
                for order in [AlbumOrder.artist, .year] {
                    _ = ShelfArrangement(browse.albums(of: browse.artists[0].id), order: order)
                    _ = ShelfArrangement(browse.albums(of: biggestTag.id), order: order)
                }
                let shelf = ShelfArrangement(albums, order: .artist)
                for query in ["m", "ma", "mad", "made-up artist 1499", "album 9999", "nothing"] + (0..<14).map({ "\($0)" }) {
                    _ = shelf.search.bestMatch(query)
                }
            }
            #expect(found == 10_000)
            runs.append(elapsed)
            print("10,000 albums grouped, filtered, sorted and searched: \(elapsed)")
            if elapsed < Self.limit { break }
        }
        #expect(runs.contains { $0 < Self.limit }, "took \(runs)")
    }
}
