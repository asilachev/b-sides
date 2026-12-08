import Foundation
import Testing

@testable import BSidesKit

/// #107: a music section's radio stations over HTTP (docs/research.md → Plex API → Stations).
/// Made-up stations and tracks only (AGENTS.md → Demo data only in the repo).
@Suite("Plex stations over HTTP")
struct PlexStationsTests {
    static let base = DemoServer.local

    static let hubs = """
        {"MediaContainer":{"size":3,"Hub":[
          {"hubIdentifier":"music.recent.added","context":"hub.music.recent.added","title":"Recently Added",
           "Metadata":[{"ratingKey":"265","key":"/library/metadata/265/children","title":"Paper Lanterns","type":"album"}]},
          {"hubIdentifier":"music.stations","context":"hub.music.stations","title":"Stations","type":"playlist",
           "Metadata":[
             {"key":"/library/sections/3/stations/1","title":"Library Radio","type":"playlist","radio":true},
             {"key":"/library/sections/3/stations/2","title":"Deep Cuts Radio","type":"playlist","radio":true},
             {"title":"No key"}
           ]}
        ]}}
        """

    static func queue(id: Int, total: Int, keys: [String]) -> String {
        let tracks = keys.map { #"{"ratingKey":"\#($0)","title":"Made-up Song \#($0)","parentRatingKey":"265"}"# }
        return #"{"MediaContainer":{"playQueueID":\#(id),"playQueueTotalCount":\#(total),"size":\#(keys.count),"Metadata":[\#(tracks.joined(separator: ","))]}}"#
    }

    static func library(on network: FakePlexNetwork) -> PlexServerLibrary {
        PlexServerLibrary(connection: DemoServer.connection(on: network))
    }

    @Test("Stations come from the section's music.stations hub, asked with includeStations")
    func stationsFromTheHub() async throws {
        let network = DemoServer.network()
        let url = Self.base + "/hubs/sections/3"
        network.route(url, .json(200, Self.hubs))

        let stations = try await Self.library(on: network).stations(section: "3")

        #expect(stations == [
            PlexStation(key: "/library/sections/3/stations/1", title: "Library Radio"),
            PlexStation(key: "/library/sections/3/stations/2", title: "Deep Cuts Radio"),
        ])
        let request = try #require(network.requests.last)
        #expect(request.url?.absoluteString == url + "?includeStations=1")
        #expect(request.value(forHTTPHeaderField: "X-Plex-Token") == DemoServer.serverToken)
    }

    @Test("A server whose hubs have no stations hub has no stations")
    func noStationsHub() async throws {
        let network = DemoServer.network()
        network.route(
            Self.base + "/hubs/sections/3",
            .json(200, #"{"MediaContainer":{"size":1,"Hub":[{"hubIdentifier":"music.recent.added","Metadata":[]}]}}"#))
        #expect(try await Self.library(on: network).stations(section: "3").isEmpty)
        // A hub matched by its context alone counts too, as python-plexapi matches it.
        network.route(
            Self.base + "/hubs/sections/3",
            .json(200, #"{"MediaContainer":{"Hub":[{"context":"hub.music.stations","Metadata":[{"key":"/s/1","title":"Radio"}]}]}}"#))
        #expect(try await Self.library(on: network).stations(section: "3").map(\.title) == ["Radio"])
    }

    @Test("A station plays through a play queue posted with the server's library URI")
    func stationPlayQueue() async throws {
        let network = DemoServer.network()
        network.route(Self.base + "/playQueues", .json(200, Self.queue(id: 41, total: 3, keys: ["301", "302", "303"])))
        let station = PlexStation(key: "/library/sections/3/stations/1", title: "Library Radio")

        let tracks = try await Self.library(on: network).tracks(station: station, count: 100)

        #expect(tracks.map(\.ratingKey) == ["301", "302", "303"])
        let request = try #require(network.requests.last)
        #expect(request.httpMethod == "POST")
        let query = URLComponents(url: try #require(request.url), resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(query.first { $0.name == "type" }?.value == "audio")
        #expect(
            query.first { $0.name == "uri" }?.value
                == "server://\(DemoServer.machineID)/com.plexapp.plugins.library/library/sections/3/stations/1")
        // Everything came in the first answer: no second request.
        #expect(!network.requests.contains { $0.url?.path.hasPrefix("/playQueues/") == true })
    }

    @Test("A station's queue longer than the first answer is read again in a window")
    func stationWindow() async throws {
        let network = DemoServer.network()
        network.route(Self.base + "/playQueues", .json(200, Self.queue(id: 41, total: 460, keys: ["301", "302"])))
        network.route(
            Self.base + "/playQueues/41",
            .json(200, Self.queue(id: 41, total: 460, keys: (301...305).map(String.init))))
        let station = PlexStation(key: "/library/sections/3/stations/1", title: "Library Radio")

        let tracks = try await Self.library(on: network).tracks(station: station, count: 4)

        #expect(tracks.map(\.ratingKey) == ["301", "302", "303", "304"])
        let window = try #require(network.requests.last)
        #expect(window.httpMethod == "GET")
        #expect(window.url?.absoluteString == Self.base + "/playQueues/41?window=4")
    }

    @Test("A library without stations has none, and a station it doesn't know fails")
    func defaultsHaveNone() async throws {
        let library = FakePlexLibrary()
        #expect(try await library.stations(section: FakePlexLibrary.section).isEmpty)
        await #expect(throws: PlexError.self) {
            try await library.tracks(station: PlexStation(key: "/s/1", title: "Radio"), count: 10)
        }
    }
}
