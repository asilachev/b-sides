import Foundation
import Testing

@testable import BSidesKit

/// docs/plan.md → #47: the library over HTTP, through the server's connection. Made-up artists
/// and albums only (AGENTS.md → Demo data only in the repo).
@Suite("Plex library over HTTP")
struct PlexServerLibraryTests {
    static let base = DemoServer.local

    static let albums = """
        {"MediaContainer":{"size":2,"offset":0,"totalSize":3,"Metadata":[
          {"ratingKey":"265","title":"Paper Lanterns","parentRatingKey":"251",
           "parentTitle":"The Quiet Orchard","year":2014,"thumb":"/library/metadata/265/thumb/1715112705",
           "addedAt":1681152176,"updatedAt":1715112705,"Genre":[{"tag":"Folk"}]},
          {"ratingKey":"266","title":"Night Ferry","parentTitle":"Harbour Lights","addedAt":1681152177}
        ]}}
        """

    static let artists = """
        {"MediaContainer":{"size":1,"offset":0,"totalSize":1,"Metadata":[
          {"ratingKey":"251","title":"The Quiet Orchard","titleSort":"Quiet Orchard",
           "addedAt":1681152176,"updatedAt":1715112705}
        ]}}
        """

    static let tracks = """
        {"MediaContainer":{"size":3,"Metadata":[
          {"ratingKey":"302","title":"Second Side","index":1,"parentIndex":2,"duration":180000},
          {"ratingKey":"301","title":"Lantern Song","index":2,"parentIndex":1,"duration":200000},
          {"ratingKey":"300","title":"Opening","index":1,"parentIndex":1,"duration":90000,
           "Media":[{"audioCodec":"flac","container":"flac",
                     "Part":[{"key":"/library/parts/300/1681152176/file.flac"}]}]}
        ]}}
        """

    static func keys(_ keys: [String], offset: Int, total: Int) -> FakePlexNetwork.Answer {
        let items = keys.map { #"{"ratingKey":"\#($0)"}"# }.joined(separator: ",")
        return .json(
            200,
            #"{"MediaContainer":{"size":\#(keys.count),"offset":\#(offset),"totalSize":\#(total),"Metadata":[\#(items)]}}"#
        )
    }

    static func library(on network: FakePlexNetwork) -> PlexServerLibrary {
        PlexServerLibrary(connection: DemoServer.connection(on: network))
    }

    /// The last request sent to `url` without its query.
    static func last(_ network: FakePlexNetwork, to url: String) throws -> URLRequest {
        try #require(
            network.requests.last {
                guard let sent = $0.url, var parts = URLComponents(url: sent, resolvingAgainstBaseURL: false)
                else { return false }
                parts.query = nil
                return parts.string == url
            })
    }

    // MARK: Endpoints

    @Test("Sections come from /library/sections, with the server's token as a header and JSON asked")
    func sections() async throws {
        let network = DemoServer.network()
        let sections = try await Self.library(on: network).sections()

        #expect(sections.map(\.title) == ["Records", "Films", "Tapes"])
        #expect(sections.filter(\.isMusic).map(\.key) == ["3", "7"])
        let request = try Self.last(network, to: Self.base + "/library/sections")
        #expect(request.url?.absoluteString == Self.base + "/library/sections")
        #expect(request.value(forHTTPHeaderField: "X-Plex-Token") == DemoServer.serverToken)
        #expect(request.value(forHTTPHeaderField: "Accept") == "application/json")
        #expect(request.value(forHTTPHeaderField: "X-Plex-Client-Identifier") != nil)
    }

    @Test("A page of albums asks for type 9 in a stable order, with the page in Plex's headers")
    func albumsPage() async throws {
        let network = DemoServer.network()
        let url = Self.base + "/library/sections/3/all"
        network.route(url, .json(200, Self.albums))

        let page = try await Self.library(on: network).albums(section: "3", start: 0, size: 2)

        #expect(page.items.map(\.title) == ["Paper Lanterns", "Night Ferry"])
        #expect(page.items.first?.genres == [PlexTag(tag: "Folk")])
        #expect(page.offset == 0 && page.totalSize == 3 && page.hasMore)
        let request = try Self.last(network, to: url)
        #expect(request.url?.absoluteString == url + "?type=9&sort=addedAt")
        #expect(request.value(forHTTPHeaderField: "X-Plex-Container-Start") == "0")
        #expect(request.value(forHTTPHeaderField: "X-Plex-Container-Size") == "2")
        #expect(request.value(forHTTPHeaderField: "X-Plex-Token") == DemoServer.serverToken)
        #expect(request.value(forHTTPHeaderField: "Accept") == "application/json")
    }

    @Test("A page of artists asks for type 8 in the same stable order")
    func artistsPage() async throws {
        let network = DemoServer.network()
        let url = Self.base + "/library/sections/3/all"
        network.route(url, .json(200, Self.artists))

        let page = try await Self.library(on: network).artists(section: "3", start: 50, size: 25)

        #expect(page.items.map(\.titleSort) == ["Quiet Orchard"])
        let request = try Self.last(network, to: url)
        #expect(request.url?.absoluteString == url + "?type=8&sort=addedAt")
        #expect(request.value(forHTTPHeaderField: "X-Plex-Container-Start") == "50")
        #expect(request.value(forHTTPHeaderField: "X-Plex-Container-Size") == "25")
    }

    @Test("Refreshes filter on the server with updatedAt>>=, encoded, from a second earlier")
    func updatedSinceFilter() async throws {
        let network = DemoServer.network()
        let url = Self.base + "/library/sections/3/all"
        network.route(url, .json(200, Self.albums))
        let library = Self.library(on: network)

        _ = try await library.albums(section: "3", updatedSince: 1_700_000_000, start: 0, size: 100)
        #expect(
            try Self.last(network, to: url).url?.absoluteString
                == url + "?type=9&sort=addedAt&updatedAt%3E%3E=1699999999")

        network.route(url, .json(200, Self.artists))
        _ = try await library.artists(section: "3", updatedSince: 1_700_000_000, start: 100, size: 100)
        let request = try Self.last(network, to: url)
        #expect(
            request.url?.absoluteString
                == url + "?type=8&sort=addedAt&updatedAt%3E%3E=1699999999")
        #expect(request.value(forHTTPHeaderField: "X-Plex-Container-Start") == "100")
    }

    @Test("The deletion sweep lists only rating keys, paging until totalSize, not the size asked")
    func ratingKeySweep() async throws {
        let network = DemoServer.network()
        let url = Self.base + "/library/sections/3/all"
        // The server sends fewer items than asked, so paging follows what it reports.
        network.route(
            url,
            .pages([
                0: Self.keys(["101", "102"], offset: 0, total: 5),
                2: Self.keys(["103", "104"], offset: 2, total: 5),
                4: Self.keys(["105"], offset: 4, total: 5),
            ]))

        let keys = try await Self.library(on: network).ratingKeys(section: "3", kind: .album)

        #expect(keys == ["101", "102", "103", "104", "105"])
        let sweep = network.requests.filter { $0.url?.path() == "/library/sections/3/all" }
        #expect(sweep.map { $0.value(forHTTPHeaderField: "X-Plex-Container-Start") } == ["0", "2", "4"])
        #expect(sweep.allSatisfy { $0.value(forHTTPHeaderField: "X-Plex-Container-Size") == "1000" })
        #expect(
            sweep.first?.url?.absoluteString
                == url + "?type=9&sort=addedAt&includeFields=ratingKey"
                + "&excludeElements=Genre%2CStyle%2CMood%2CImage%2CCountry")
    }

    @Test("Items by rating key come from /library/metadata in batches, leaving unknown keys out")
    func metadataBatches() async throws {
        let network = DemoServer.network()
        let keys = (1...150).map { String(1000 + $0) }
        let first = Self.base + "/library/metadata/" + keys[0..<100].joined(separator: ",")
        let second = Self.base + "/library/metadata/" + keys[100...].joined(separator: ",")
        network.route(first, .json(200, Self.albums))
        // Plex answers 404 when it knows none of the keys.
        network.route(second, .json(404, "{}"))

        let albums = try await Self.library(on: network).albums(section: "3", ratingKeys: keys)

        #expect(albums.map(\.ratingKey) == ["265", "266"])
        #expect(try Self.last(network, to: first).url?.absoluteString == first)
        #expect(try Self.last(network, to: second).url?.absoluteString == second)
    }

    @Test("Artists by rating key ask /library/metadata with the keys joined by commas")
    func artistsByKey() async throws {
        let network = DemoServer.network()
        let url = Self.base + "/library/metadata/251,252"
        network.route(url, .json(200, Self.artists))

        let artists = try await Self.library(on: network).artists(
            section: "3", ratingKeys: ["251", "252"])

        #expect(artists.map(\.title) == ["The Quiet Orchard"])
        #expect(try Self.last(network, to: url).url?.absoluteString == url)
    }

    @Test("Tracks by rating key ask /library/metadata with the keys joined by commas (#81)")
    func tracksByKey() async throws {
        let network = DemoServer.network()
        let url = Self.base + "/library/metadata/301,302"
        network.route(url, .json(200, Self.tracks))

        let tracks = try await Self.library(on: network).tracks(ratingKeys: ["301", "302"])

        #expect(!tracks.isEmpty)
        #expect(try Self.last(network, to: url).url?.absoluteString == url)
    }

    @Test("No rating keys means no request")
    func noKeysNoRequest() async throws {
        let network = DemoServer.network()
        let albums = try await Self.library(on: network).albums(section: "3", ratingKeys: [])
        #expect(albums.isEmpty)
        #expect(network.requests.isEmpty)
    }

    @Test("An album's tracks come from its children, in disc and track order")
    func tracks() async throws {
        let network = DemoServer.network()
        let url = Self.base + "/library/metadata/265/children"
        network.route(url, .json(200, Self.tracks))

        let tracks = try await Self.library(on: network).tracks(album: "265")

        #expect(tracks.map(\.title) == ["Opening", "Lantern Song", "Second Side"])
        #expect(tracks.first?.media.first?.parts.first?.key == "/library/parts/300/1681152176/file.flac")
        #expect(try Self.last(network, to: url).url?.absoluteString == url)
    }

    @Test("Covers come from the photo transcoder, filled and upscaled, with the token as a header")
    func coverURL() async throws {
        let network = DemoServer.network()
        let url = Self.base + "/photo/:/transcode"
        network.route(url, .json(200, "demo-image-bytes"))

        let image = try await Self.library(on: network).cover(
            "/library/metadata/265/thumb/1715112705", size: 600)

        #expect(image == Data("demo-image-bytes".utf8))
        let request = try Self.last(network, to: url)
        #expect(
            request.url?.absoluteString
                == url + "?url=%2Flibrary%2Fmetadata%2F265%2Fthumb%2F1715112705"
                + "&width=600&height=600&minSize=1&upscale=1")
        #expect(request.value(forHTTPHeaderField: "X-Plex-Token") == DemoServer.serverToken)
        #expect(request.value(forHTTPHeaderField: "Accept") == "image/*")
    }

    // MARK: Failures

    @Test("When the local connection dies mid-paging, the next page comes from the remote one")
    func failoverMidPaging() async throws {
        let network = DemoServer.network()
        for base in [DemoServer.local, DemoServer.remote] {
            network.route(base + "/library/sections/3/all", .json(200, Self.albums))
        }
        let library = Self.library(on: network)
        _ = try await library.albums(section: "3", start: 0, size: 2)
        #expect(await library.connection.current?.uri.absoluteString == DemoServer.local)

        for path in ["/identity", "/library/sections/3/all"] {
            network.route(DemoServer.local + path, .offline)
            network.route(DemoServer.localHTTP + path, .offline)
        }
        let page = try await library.albums(section: "3", start: 2, size: 2)

        #expect(page.items.count == 2)
        #expect(await library.connection.current?.uri.absoluteString == DemoServer.remote)
        let request = try Self.last(network, to: DemoServer.remote + "/library/sections/3/all")
        #expect(request.value(forHTTPHeaderField: "X-Plex-Container-Start") == "2")
        #expect(
            request.url?.absoluteString
                == DemoServer.remote + "/library/sections/3/all?type=9&sort=addedAt")
        #expect(request.value(forHTTPHeaderField: "X-Plex-Token") == DemoServer.serverToken)
    }

    @Test("A 503 while paging surfaces as the server starting up")
    func startingUpMidPaging() async throws {
        let network = DemoServer.network()
        let url = Self.base + "/library/sections/3/all"
        network.route(
            url,
            .pages([
                0: Self.keys(["101", "102"], offset: 0, total: 4),
                2: .json(503, DemoServer.maintenance, headers: ["Retry-After": "30"]),
            ]))
        let library = Self.library(on: network)

        await #expect(throws: PlexError.serverStartingUp(retryAfter: 30)) {
            try await library.ratingKeys(section: "3", kind: .artist)
        }
        #expect(await library.connection.status == .startingUp(retryAfter: 30))
    }

    @Test("An answer that isn't the expected JSON is an invalid response")
    func invalidJSON() async {
        let network = DemoServer.network()
        network.route(Self.base + "/library/metadata/265/children", .json(200, "<MediaContainer/>"))
        await #expect(throws: PlexError.invalidResponse) {
            try await Self.library(on: network).tracks(album: "265")
        }
    }

    @Test("The token never shows in any URL or error the library produces")
    func tokenNeverInURLsOrErrors() async throws {
        let network = DemoServer.network()
        let all = Self.base + "/library/sections/3/all"
        network.route(all, .json(200, Self.albums))
        network.route(Self.base + "/library/metadata/265/children", .json(200, Self.tracks))
        network.route(Self.base + "/photo/:/transcode", .json(200, "demo-image-bytes"))
        let library = Self.library(on: network)

        _ = try await library.sections()
        _ = try await library.albums(section: "3", start: 0, size: 2)
        _ = try await library.albums(section: "3", updatedSince: 1, start: 0, size: 2)
        _ = try await library.tracks(album: "265")
        _ = try await library.cover("/library/metadata/265/thumb/1715112705", size: 300)

        var errors: [any Error] = []
        for answer: FakePlexNetwork.Answer in [
            .json(404, "{}"), .json(503, DemoServer.maintenance, headers: ["Retry-After": "5"]),
            .json(500, "{}"), .json(200, "not json"),
        ] {
            network.route(Self.base + "/library/metadata/9/children", answer)
            do {
                _ = try await library.tracks(album: "9")
            } catch {
                errors.append(error)
            }
        }
        #expect(errors.count == 4)

        let texts =
            network.requests.compactMap(\.url?.absoluteString)
            + errors.flatMap { ["\($0)", String(reflecting: $0), $0.localizedDescription] }
        for text in texts {
            #expect(!text.contains(DemoServer.serverToken), "\(text)")
            #expect(!text.contains("X-Plex-Token"), "\(text)")
        }
        #expect(network.requests.allSatisfy {
            $0.value(forHTTPHeaderField: "X-Plex-Token") == DemoServer.serverToken
        })
    }
}
