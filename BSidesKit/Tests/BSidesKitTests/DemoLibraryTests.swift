import BSidesDemo
import BSidesKit
import Foundation
import ImageIO
import Testing

/// docs/plan.md → #3: a made-up library, shaped like Plex's answers, with the awkward cases a
/// real one has.
@Suite("Demo library")
struct DemoLibraryTests {
    let library = DemoPlexLibrary()
    let section = DemoPlexLibrary.musicSection

    private func allAlbums() async throws -> [PlexAlbum] {
        try await library.albums(section: section, start: 0, size: 1_000).items
    }

    @Test("It has one music section among others")
    func sections() async throws {
        let sections = try await library.sections()
        #expect(sections.filter(\.isMusic).map(\.key) == [section])
        #expect(sections.contains { !$0.isMusic })
    }

    @Test("It has about 120 albums")
    func albumCount() async throws {
        #expect(try await allAlbums().count == 120)
    }

    @Test("It has Plex's four stations, each playing tracks of its own kind")
    func stations() async throws {
        let stations = try await library.stations(section: section)
        #expect(stations.map(\.title) == ["Library Radio", "Deep Cuts Radio", "Time Travel Radio", "Random Album Radio"])
        let albums = Dictionary(uniqueKeysWithValues: try await allAlbums().map { ($0.ratingKey, $0) })
        for station in stations {
            let tracks = try await library.tracks(station: station, count: 40)
            #expect(!tracks.isEmpty && tracks.count <= 40, "\(station.title)")
            // The same every run.
            #expect(try await library.tracks(station: station, count: 40) == tracks)
        }
        let deepCuts = try await library.tracks(station: stations[1], count: 1_000)
        #expect(deepCuts.allSatisfy { (albums[$0.parentRatingKey ?? ""]?.viewCount ?? 0) == 0 })
        let nineties = try await library.tracks(station: stations[2], count: 1_000)
        #expect(nineties.allSatisfy { (1990..<2000).contains(albums[$0.parentRatingKey ?? ""]?.year ?? 0) })
        let oneAlbum = try await library.tracks(station: stations[3], count: 1_000)
        #expect(Set(oneAlbum.map(\.parentRatingKey)).count == 1)
        await #expect(throws: PlexError.self) {
            try await library.tracks(station: PlexStation(key: "/nowhere", title: "Nowhere"), count: 1)
        }
    }

    @Test("Most albums have a style or two, from their genre")
    func styles() async throws {
        let albums = try await allAlbums()
        #expect(albums.filter { !$0.styles.isEmpty }.count > albums.count / 2)
        #expect(albums.allSatisfy { $0.styles.count <= 2 })
    }

    @Test("Copies make a big library whose albums keep their tracks and covers")
    func copiesMakeABigLibrary() async throws {
        let big = DemoPlexLibrary(copies: 84)
        let albums = try await big.albums(section: section, start: 0, size: 20_000).items
        #expect(albums.count == 10_080)
        #expect(Set(albums.map(\.ratingKey)).count == albums.count)
        let copy = try #require(albums.last)
        #expect(copy.ratingKey.hasSuffix("~83"))
        let original = try #require(try await allAlbums().first { copy.ratingKey.hasPrefix($0.ratingKey + "~") })
        #expect(try await big.tracks(album: copy.ratingKey) == (try await library.tracks(album: original.ratingKey)))
        #expect(copy.thumb == original.thumb)
    }

    @Test("It has compilations, filed under Various Artists, whose tracks name their own artists")
    func compilations() async throws {
        let compilations = try await allAlbums().filter { $0.parentTitle == "Various Artists" }
        #expect(compilations.count >= 3)
        let tracks = try await library.tracks(album: try #require(compilations.first).ratingKey)
        #expect(tracks.allSatisfy { $0.originalTitle != nil && $0.artist != "Various Artists" })
    }

    @Test("It has albums without a year")
    func missingYears() async throws {
        #expect(try await allAlbums().contains { $0.year == nil })
    }

    @Test("It has long titles")
    func longTitles() async throws {
        #expect(try await allAlbums().contains { $0.title.count > 60 })
    }

    @Test("It has doubles: one title by two artists, and a deluxe edition")
    func doubles() async throws {
        let albums = try await allAlbums()
        let byTitle = Dictionary(grouping: albums, by: \.title)
        #expect(byTitle.values.contains { Set($0.map(\.parentTitle)).count > 1 })
        let deluxe = try #require(albums.first { $0.title.hasSuffix(" (Deluxe Edition)") })
        let original = String(deluxe.title.dropLast(" (Deluxe Edition)".count))
        #expect(albums.contains { $0.title == original && $0.parentTitle == deluxe.parentTitle })
    }

    @Test("Every album has its tracks, in disc and track order, and the right count")
    func tracks() async throws {
        for album in try await allAlbums() {
            let tracks = try await library.tracks(album: album.ratingKey)
            #expect(tracks.count == album.leafCount)
            let order = tracks.map { [$0.parentIndex ?? 1, $0.index ?? 0] }
            #expect(order == order.sorted { $0.lexicographicallyPrecedes($1) })
            #expect(tracks.allSatisfy { $0.media.first?.parts.first?.key.hasPrefix("/library/parts/") == true })
        }
    }

    @Test("It has a multi-disc album")
    func multiDisc() async throws {
        var found = false
        for album in try await allAlbums() {
            let tracks = try await library.tracks(album: album.ratingKey)
            if Set(tracks.compactMap(\.parentIndex)).count > 1 { found = true; break }
        }
        #expect(found)
    }

    @Test("Paging returns the pages a server would, and stops at the end")
    func paging() async throws {
        var seen: [String] = []
        var start = 0
        while true {
            let page = try await library.albums(section: section, start: start, size: 50)
            seen += page.items.map(\.ratingKey)
            #expect(page.totalSize == 120)
            guard page.hasMore else { break }
            start = page.offset + page.items.count
        }
        #expect(seen.count == 120)
        #expect(Set(seen).count == 120)
        let past = try await library.albums(section: section, start: 500, size: 50)
        #expect(past.items.isEmpty && !past.hasMore)
    }

    @Test("Unknown sections and albums are not found, as on a server")
    func notFound() async {
        await #expect(throws: PlexError.self) {
            try await library.albums(section: "999", start: 0, size: 10)
        }
        await #expect(throws: PlexError.notFound("/library/metadata/nope/children")) {
            try await library.tracks(album: "nope")
        }
    }

    @Test("Every album gets a square cover of the size asked, the same every time")
    func covers() async throws {
        let albums = try await allAlbums()
        let album = try #require(albums.first)
        let thumb = try #require(album.thumb)
        let png = try await library.cover(thumb, size: 120)
        let source = try #require(CGImageSourceCreateWithData(png as CFData, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(image.width == 120 && image.height == 120)
        #expect(try await library.cover(thumb, size: 120) == png)
        #expect(Set(albums.map { DemoCover(album: $0).motif }).count == DemoCover.Motif.allCases.count)
    }

    @Test("Some albums have no Plex colours and some no cover, so the shelf's fallbacks show")
    func fallbacksInFixtures() async throws {
        let albums = try await allAlbums()
        let colourless = albums.filter { $0.ultraBlurColors == nil }
        #expect(colourless.count == 12)
        #expect(albums.filter { $0.thumb == nil }.count == 3)
        // A colourless album's cover is still drawn in a palette, not one default for them all.
        #expect(Set(colourless.map { DemoCover(album: $0).cover.background }).count > 4)
    }
}

/// Plex's JSON decodes as the app expects (docs/research.md → Plex API).
@Suite("Plex JSON")
struct PlexJSONTests {
    @Test("Cover colours decode from an object or a list of one")
    func ultraBlurBothForms() throws {
        let object = #"{"topLeft":"44181b","topRight":"55140b","bottomRight":"9a3936","bottomLeft":"31313a"}"#
        let fromObject = try JSONDecoder().decode(PlexUltraBlurColors.self, from: Data(object.utf8))
        let fromList = try JSONDecoder().decode(PlexUltraBlurColors.self, from: Data("[\(object)]".utf8))
        #expect(fromObject == fromList)
        #expect(fromObject.topLeft == "44181b")
    }

    @Test("A sparse album decodes, with missing fields left empty")
    func sparseAlbum() throws {
        let json = #"{"MediaContainer":{"size":1,"Metadata":[{"ratingKey":"abc","title":"Untitled"}]}}"#
        let page = try JSONDecoder().decode(PlexResponse<PlexPage<PlexAlbum>>.self, from: Data(json.utf8))
            .mediaContainer
        let album = try #require(page.items.first)
        #expect(album.ratingKey == "abc" && album.year == nil && album.genres.isEmpty)
        #expect(page.totalSize == 1 && !page.hasMore)
    }

    @Test("An empty list may leave out its items")
    func emptyList() throws {
        let json = #"{"MediaContainer":{"size":0,"totalSize":0,"offset":0}}"#
        let page = try JSONDecoder().decode(PlexResponse<PlexPage<PlexTrack>>.self, from: Data(json.utf8))
            .mediaContainer
        #expect(page.items.isEmpty)
    }
}
