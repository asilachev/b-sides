import BSidesDemo
import Foundation
import Testing

@testable import BSidesKit

/// #79: the seekprint's levels from a fake server's loudness analysis, kept on disk, and the
/// demo's made-up ones. Made-up tracks only (AGENTS.md → Demo data only in the repo).
@Suite("Track levels")
struct TrackLevelsTests {
    static let base = DemoServer.local
    static let trackURL = base + "/library/metadata/300"
    static let levelsURL = base + "/library/streams/9001/levels"

    /// A made-up track with its audio stream, as `/library/metadata/{key}` lists it.
    static let track = """
        {"MediaContainer":{"size":1,"Metadata":[
          {"ratingKey":"300","title":"Opening","duration":90000,
           "Media":[{"audioCodec":"flac","container":"flac",
             "Part":[{"key":"/library/parts/300/1681152176/file.flac",
               "Stream":[{"id":9001,"streamType":2,"codec":"flac","loudness":-11.2},
                         {"id":9002,"streamType":4,"codec":"jpeg"}]}]}]}
        ]}}
        """

    static let levels = """
        {"MediaContainer":{"size":4,"totalSamples":"1935",
          "Level":[{"v":-20.5},{"v":-10.0},{"v":"-12.25"},{"v":-31}]}}
        """

    static func network(levels: FakePlexNetwork.Answer) -> FakePlexNetwork {
        let network = DemoServer.network()
        network.route(trackURL, .json(200, track))
        network.route(levelsURL, levels)
        return network
    }

    static func folder() -> URL {
        FileManager.default.temporaryDirectory.appending(
            path: "TrackLevelsTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    }

    // MARK: The server

    @Test("Levels come from the track's audio stream, subsampled, with the token as a header")
    func levelsFromTheAudioStream() async throws {
        let network = Self.network(levels: .json(200, Self.levels))
        let library = PlexServerLibrary(connection: DemoServer.connection(on: network))

        let levels = try await library.levels(track: "300", samples: 128)

        #expect(levels == [-20.5, -10, -12.25, -31])
        let request = try #require(network.requests.last { $0.url?.path() == "/library/streams/9001/levels" })
        #expect(request.url?.absoluteString == Self.levelsURL + "?subsample=128")
        #expect(request.value(forHTTPHeaderField: "X-Plex-Token") == DemoServer.serverToken)
        #expect(request.value(forHTTPHeaderField: "Accept") == "application/json")
    }

    @Test("A track the server hasn't analysed (404) has no levels")
    func notAnalysed() async throws {
        let network = Self.network(levels: .json(404, ""))
        let library = PlexServerLibrary(connection: DemoServer.connection(on: network))
        #expect(try await library.levels(track: "300", samples: 128) == nil)
    }

    @Test("An empty answer, or a track without an audio stream, has no levels")
    func emptyOrNoStream() async throws {
        let empty = Self.network(levels: .json(200, #"{"MediaContainer":{"size":0}}"#))
        #expect(
            try await PlexServerLibrary(connection: DemoServer.connection(on: empty))
                .levels(track: "300", samples: 128) == nil)

        let noStream = DemoServer.network()
        noStream.route(
            Self.trackURL,
            .json(200, #"{"MediaContainer":{"Metadata":[{"ratingKey":"300","title":"Opening","Media":[{"Part":[{"key":"/p"}]}]}]}}"#))
        #expect(
            try await PlexServerLibrary(connection: DemoServer.connection(on: noStream))
                .levels(track: "300", samples: 128) == nil)
        #expect(!noStream.requests.contains { $0.url?.path().contains("/levels") == true })
    }

    @Test("A stream that doesn't decode leaves the track playable")
    func badStreamKeepsTheTrack() throws {
        let json = #"{"ratingKey":"1","title":"T","Media":[{"Part":[{"key":"/p","Stream":[{"streamType":2}]}]}]}"#
        let track = try JSONDecoder().decode(PlexTrack.self, from: Data(json.utf8))
        #expect(track.media.first?.parts.first?.key == "/p")
        #expect(track.media.first?.parts.first?.audioStream == nil)
    }

    // MARK: The cache

    @Test("Fetched levels are kept on disk, so the server is asked once per track")
    func cachedOnDisk() async throws {
        let network = Self.network(levels: .json(200, Self.levels))
        let folder = Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let cache = TrackLevelsCache(folder: folder)
        let source = PlexTrackLevels(connection: DemoServer.connection(on: network), cache: cache)

        #expect(await source.levels(for: "300") == [-20.5, -10, -12.25, -31])
        let asked = network.requests.count
        #expect(await source.levels(for: "300") == [-20.5, -10, -12.25, -31])
        #expect(network.requests.count == asked)

        // A new run reads them from the disk too.
        let again = PlexTrackLevels(connection: DemoServer.connection(on: network), cache: cache)
        #expect(await again.levels(for: "300") == [-20.5, -10, -12.25, -31])
        #expect(network.requests.count == asked)
    }

    @Test("A track without levels isn't asked for again in the same run, nor kept on disk")
    func missingRememberedForTheRun() async throws {
        let network = Self.network(levels: .json(404, ""))
        let folder = Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = PlexTrackLevels(
            connection: DemoServer.connection(on: network), cache: TrackLevelsCache(folder: folder))

        #expect(await source.levels(for: "300") == nil)
        let asked = network.requests.count
        #expect(await source.levels(for: "300") == nil)
        #expect(network.requests.count == asked)
        #expect(!FileManager.default.fileExists(atPath: folder.path(percentEncoded: false) + "300.json"))
    }

    @Test("A failed request isn't remembered: the next one asks again")
    func failureRetried() async throws {
        let network = Self.network(levels: .json(500, ""))
        let source = PlexTrackLevels(connection: DemoServer.connection(on: network), cache: nil)
        #expect(await source.levels(for: "300") == nil)
        network.route(Self.levelsURL, .json(200, Self.levels))
        #expect(await source.levels(for: "300") == [-20.5, -10, -12.25, -31])
    }

    @Test("A cache file of another version reads as missing")
    func otherVersionIsMissing() throws {
        let folder = Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let cache = TrackLevelsCache(folder: folder)
        try cache.save([-1, -2], for: "300")
        #expect(cache.load("300") == [-1, -2])
        try Data(#"{"version":99,"levels":[-1]}"#.utf8).write(to: folder.appending(path: "300.json"))
        #expect(cache.load("300") == nil)
        #expect(cache.load("unknown") == nil)
    }

    @Test("Levels live under Caches, by server")
    func cacheFolder() throws {
        let cache = try TrackLevelsCache.standard(server: "demo-machine-0001")
        #expect(cache.folder.path(percentEncoded: false).contains("/Caches/B-Sides/Levels/demo-machine-0001"))
    }

    // MARK: The demo

    @Test("The demo's levels are made up from the track's key: the same every time, in range")
    func demoLevels() async {
        let first = DemoTrackLevels.levels(for: "demo-track-1")
        #expect(first.count == trackLevelsSamples)
        #expect(first == DemoTrackLevels.levels(for: "demo-track-1"))
        #expect(first != DemoTrackLevels.levels(for: "demo-track-2"))
        #expect(first.allSatisfy { $0 >= -42 && $0 <= -4 })
        #expect(await DemoTrackLevels().levels(for: "demo-track-1") == first)
        // Enough shape to draw: the bars don't all come out the same.
        #expect(Set(Seekprint(levels: first, bars: 50).heights).count > 10)
    }
}
