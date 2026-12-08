import BSidesDemo
import Foundation
import Testing

@testable import BSidesKit

/// #127: the server's own playlists, plain and smart, read over HTTP and never written
/// (docs/research.md → Plex API → Playlists). Made-up playlists and tracks only.
@Suite("Plex playlists over HTTP")
struct PlexPlaylistsTests {
    static let base = DemoServer.local

    static let list = """
        {"MediaContainer":{"size":3,"Metadata":[
          {"ratingKey":"501","key":"/playlists/501/items","type":"playlist","title":"Invented Mix","smart":false,
           "playlistType":"audio","leafCount":2,"duration":400000,"composite":"/playlists/501/composite/1"},
          {"ratingKey":"502","key":"/playlists/502/items","type":"playlist","title":"Made-up Smart","smart":true,
           "playlistType":"audio","leafCount":40},
          {"ratingKey":503,"title":"Numbered Key","smart":"1"}
        ]}}
        """

    static func items(_ keys: [String], start: Int, total: Int) -> String {
        let tracks = keys.map { #"{"ratingKey":"\#($0)","title":"Made-up Song \#($0)","parentRatingKey":"265"}"# }
        return #"{"MediaContainer":{"offset":\#(start),"totalSize":\#(total),"size":\#(keys.count),"Metadata":[\#(tracks.joined(separator: ","))]}}"#
    }

    static func library(on network: FakePlexNetwork) -> PlexServerLibrary {
        PlexServerLibrary(connection: DemoServer.connection(on: network))
    }

    @Test("Playlists are listed with playlistType=audio, plain and smart")
    func listsAudioPlaylists() async throws {
        let network = DemoServer.network()
        network.route(Self.base + "/playlists", .json(200, Self.list))

        let playlists = try await Self.library(on: network).playlists()

        #expect(playlists.map(\.title) == ["Invented Mix", "Made-up Smart", "Numbered Key"])
        #expect(playlists.map(\.isSmart) == [false, true, true])
        #expect(playlists[2].ratingKey == "503")
        #expect(playlists[0].leafCount == 2 && playlists[0].duration == 400_000)
        let request = try #require(network.requests.last)
        #expect(request.url?.absoluteString == Self.base + "/playlists?playlistType=audio")
        #expect(request.httpMethod == "GET")
        #expect(request.value(forHTTPHeaderField: "X-Plex-Token") == DemoServer.serverToken)
    }

    @Test("A playlist's items are paged until the server has sent them all")
    func itemsArePaged() async throws {
        let network = DemoServer.network()
        network.route(
            Self.base + "/playlists/502/items",
            .pages([
                0: .json(200, Self.items(["1", "2"], start: 0, total: 3)),
                2: .json(200, Self.items(["3"], start: 2, total: 3)),
            ]))
        let playlist = PlexPlaylist(ratingKey: "502", title: "Made-up Smart", isSmart: true)

        let tracks = try await Self.library(on: network).tracks(playlist: playlist)

        #expect(tracks.map(\.ratingKey) == ["1", "2", "3"])
        #expect(network.requests.count { $0.url?.path == "/playlists/502/items" } == 2)
    }

    @Test("Reading playlists never writes to the server")
    func readOnly() async throws {
        let network = DemoServer.network()
        network.route(Self.base + "/playlists", .json(200, Self.list))
        network.route(Self.base + "/playlists/501/items", .json(200, Self.items(["9"], start: 0, total: 1)))
        let library = Self.library(on: network)
        for playlist in try await library.playlists().prefix(1) {
            _ = try await library.tracks(playlist: playlist)
        }
        #expect(network.requests.allSatisfy { $0.httpMethod == "GET" })
    }

    @Test("A library that has no playlists lists none")
    func defaultHasNone() async throws {
        #expect(try await UnreachableFake().playlists().isEmpty)
    }

    @Test("The demo server has a plain and a smart playlist, and plays both")
    func demoPlaylists() async throws {
        let demo = DemoPlexLibrary()
        let playlists = try await demo.playlists()
        #expect(playlists.count == 2)
        #expect(playlists.map(\.isSmart) == [false, true])
        for playlist in playlists {
            let tracks = try await demo.tracks(playlist: playlist)
            #expect(!tracks.isEmpty)
            #expect(tracks.count == playlist.leafCount)
        }
    }
}

/// A library with nothing but the protocol's defaults for playlists.
private struct UnreachableFake: PlexLibrary {
    func sections() async throws -> [PlexSection] { [] }
    func artists(section: String, start: Int, size: Int) async throws -> PlexPage<PlexArtist> {
        PlexPage(items: [], offset: 0, totalSize: 0)
    }
    func albums(section: String, start: Int, size: Int) async throws -> PlexPage<PlexAlbum> {
        PlexPage(items: [], offset: 0, totalSize: 0)
    }
    func tracks(album ratingKey: String) async throws -> [PlexTrack] { [] }
    func cover(_ thumb: String, size: Int) async throws -> Data { Data() }
}
