import Foundation
import Testing

@testable import BSidesDemo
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

    // MARK: The demo (#79, #97)

    /// Keys in the demo library's form, enough to see the variety.
    static let demoKeys = (1000..<1120).map(String.init)

    @Test("The demo's levels are made up from the track's key: the same every time, in range")
    func demoLevels() async {
        let first = DemoTrackLevels.levels(for: "demo-track-1")
        #expect(first.count == trackLevelsSamples)
        #expect(first == DemoTrackLevels.levels(for: "demo-track-1"))
        #expect(first.allSatisfy { DemoTrackLevels.range.contains($0) })
        #expect(await DemoTrackLevels().levels(for: "demo-track-1") == first)
        #expect(DemoTrackLevels.levels(for: "1043", count: 0).isEmpty)
        // Enough shape to draw: the bars don't all come out the same.
        #expect(Set(Seekprint(levels: first, bars: 86).heights).count > 40)
    }

    @Test("Every demo track is deterministic and in range")
    func demoLevelsDeterministic() {
        for key in Self.demoKeys {
            let levels = DemoTrackLevels.levels(for: key)
            #expect(levels == DemoTrackLevels.levels(for: key))
            #expect(levels.allSatisfy { DemoTrackLevels.range.contains($0) })
        }
    }

    @Test("No two demo tracks look alike")
    func demoTracksDiffer() {
        let drawn = Self.demoKeys.prefix(60).map { Seekprint(levels: DemoTrackLevels.levels(for: $0), bars: 86).heights }
        for i in drawn.indices {
            for j in drawn.indices where j > i {
                // On average each bar differs by more than a twentieth of the height.
                #expect(Self.meanDifference(drawn[i], drawn[j]) > 0.05, "tracks \(i) and \(j)")
            }
        }
    }

    @Test("A demo track never repeats a pattern: shifted along itself, it never lines up")
    func demoLevelsNeverRepeat() {
        for key in Self.demoKeys {
            let heights = Seekprint(levels: DemoTrackLevels.levels(for: key), bars: 86).heights
            #expect(Self.repeatDistance(heights) > 0.3, "track \(key)")
        }
        // The measure catches a repeating pattern, like #79's verse and chorus blocks.
        let blocks = (0..<86).map { ($0 / 9).isMultiple(of: 2) ? 0.5 : 0.9 }
        #expect(Self.repeatDistance(blocks) < 0.05)
    }

    @Test("A demo song has sections of different lengths, from intro to outro")
    func demoSectionsVary() {
        for key in Self.demoKeys {
            var random = SeededRandom(seed: DemoTrackLevels.seed(key))
            let sections = DemoTrackLevels.sections(&random)
            #expect(sections.count >= 6)
            #expect(abs((sections.last?.end ?? 0) - 1) < 1e-9)
            let ends = sections.map(\.end)
            let lengths = zip([0] + ends, ends).map { $1 - $0 }
            #expect(lengths.allSatisfy { $0 > 0 })
            // Not a pattern of equal parts: the lengths vary by more than 15% of their mean.
            let mean = lengths.reduce(0, +) / Double(lengths.count)
            let deviation = sqrt(lengths.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(lengths.count))
            #expect(deviation / mean > 0.15, "track \(key)")
        }
    }

    /// The mean of the bars' differences in height.
    static func meanDifference(_ a: [Double], _ b: [Double]) -> Double {
        zip(a, b).reduce(0) { $0 + abs($1.0 - $1.1) } / Double(min(a.count, b.count))
    }

    /// How far `heights` stays from itself shifted by any lag from 6 bars to half its length: the
    /// smallest mean difference over the overlap, as a share of how much the heights vary. A
    /// pattern that repeats comes out near 0 at its period.
    static func repeatDistance(_ heights: [Double]) -> Double {
        let mean = heights.reduce(0, +) / Double(heights.count)
        let spread = sqrt(heights.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(heights.count))
        let closest = (6...(heights.count / 2)).map { lag in
            meanDifference(Array(heights[..<(heights.count - lag)]), Array(heights[lag...]))
        }.min() ?? 0
        return closest / spread
    }
}
