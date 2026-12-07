import BSidesDemo
import CoreGraphics
import Foundation
import ImageIO
import Synchronization
import Testing

@testable import BSidesKit

/// A server whose covers are drawn on the fly: every thumb gets the same red-striped PNG, so
/// every file has the same size. Counts the calls and the sizes asked; can 404, fail or be slow.
final class CoverServer: PlexLibrary {
    struct State {
        var calls: [String] = []
        var sizes: [Int] = []
        var notFound: Set<String> = []
        var offline = false
        var delay: Duration = .zero
    }

    let state = Mutex(State())
    static let red = CoverColour(red: 0.8, green: 0.1, blue: 0.1)
    static let png = try! GeneratedCover(
        motif: .stripes, background: red, ink: CoverColour(red: 0.1, green: 0.1, blue: 0.8),
        accent: CoverColour(red: 0.9, green: 0.9, blue: 0.2)
    ).png(size: 256)

    var calls: [String] { state.withLock { $0.calls } }

    func cover(_ thumb: String, size: Int) async throws -> Data {
        let (delay, offline, notFound) = state.withLock { state in
            state.calls.append(thumb)
            state.sizes.append(size)
            return (state.delay, state.offline, state.notFound.contains(thumb))
        }
        try await Task.sleep(for: delay)
        if offline { throw URLError(.notConnectedToInternet) }
        if notFound { throw PlexError.notFound(thumb) }
        return Self.png
    }

    func sections() async throws -> [PlexSection] { [] }
    func artists(section: String, start: Int, size: Int) async throws -> PlexPage<PlexArtist> {
        PlexPage(items: [], offset: 0, totalSize: 0)
    }
    func albums(section: String, start: Int, size: Int) async throws -> PlexPage<PlexAlbum> {
        PlexPage(items: [], offset: 0, totalSize: 0)
    }
    func tracks(album ratingKey: String) async throws -> [PlexTrack] { [] }
}

/// docs/plan.md → #8: covers from the server at the size each view needs, cached on disk with a
/// size cap; spine colours from Plex, else the cover's dominant colour.
@Suite("Cover cache")
struct CoverCacheTests {
    private func image(_ lookup: CoverLookup) -> CGImage? {
        if case .found(let image, _) = lookup { image } else { nil }
    }

    private func coverFiles(in folder: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? [])
            .filter { $0.hasSuffix(".cover") }
    }

    @Test("A miss fetches the cover at the next size step; a hit comes from memory")
    func missThenHit() async throws {
        let server = CoverServer()
        let cache = CoverCache(library: server, directory: nil)
        let first = try #require(image(await cache.cover("/t/1", pixels: 200)))
        let second = try #require(image(await cache.cover("/t/1", pixels: 200)))
        #expect(first === second)
        #expect(server.calls == ["/t/1"])
        #expect(server.state.withLock { $0.sizes } == [256])
        #expect(first.width == 200 && first.height == 200)
    }

    @Test("Sizes snap to a few steps")
    func buckets() {
        #expect(CoverCache.bucket(for: 1) == 128)
        #expect(CoverCache.bucket(for: 810) == 1024)
        #expect(CoverCache.bucket(for: 1024) == 1024)
        #expect(CoverCache.bucket(for: 2100) == 2560)
    }

    @Test("Covers on disk serve a new cache without fetching")
    func diskSurvivesNewInstance() async throws {
        let folder = TemporaryDirectory()
        let server = CoverServer()
        _ = await CoverCache(library: server, directory: folder.url).cover("/t/1", pixels: 200)
        let reopened = CoverCache(library: server, directory: folder.url)
        #expect(image(await reopened.cover("/t/1", pixels: 220)) != nil)
        #expect(server.calls == ["/t/1"])
        #expect(coverFiles(in: folder.url).count == 1)
    }

    @Test("A changed cover has a new thumb, so it is fetched again")
    func newThumbFetchesAgain() async {
        let server = CoverServer()
        let cache = CoverCache(library: server, directory: nil)
        _ = await cache.cover("/library/metadata/1/thumb/100", pixels: 100)
        _ = await cache.cover("/library/metadata/1/thumb/200", pixels: 100)
        #expect(server.calls.count == 2)
    }

    @Test("Past the disk budget the least recently used covers are removed")
    func diskBudgetEvictsLeastRecentlyUsed() async throws {
        let folder = TemporaryDirectory()
        let server = CoverServer()
        let size = CoverServer.png.count
        // Room for two covers and a bit: the third goes over and the oldest leaves.
        let cache = CoverCache(library: server, directory: folder.url, memoryBudget: 1, diskBudget: 3 * size - 1)
        _ = await cache.cover("/t/a", pixels: 100)
        _ = await cache.cover("/t/b", pixels: 100)
        // Memory keeps only the last cover, so this reads "a" from the disk and marks it used.
        _ = await cache.cover("/t/a", pixels: 100)
        _ = await cache.cover("/t/c", pixels: 100)
        #expect(server.calls == ["/t/a", "/t/b", "/t/c"])
        #expect(await cache.diskBytes() <= 3 * size - 1)
        #expect(coverFiles(in: folder.url).count == 2)

        // "b" was the least recently used, so it's the one fetched again.
        let reopened = CoverCache(library: server, directory: folder.url, memoryBudget: 1)
        _ = await reopened.cover("/t/a", pixels: 100)
        _ = await reopened.cover("/t/c", pixels: 100)
        _ = await reopened.cover("/t/b", pixels: 100)
        #expect(server.calls == ["/t/a", "/t/b", "/t/c", "/t/b"])
    }

    @Test("Concurrent requests for the same cover share one fetch")
    func concurrentRequestsShareOneFetch() async {
        let server = CoverServer()
        server.state.withLock { $0.delay = .milliseconds(100) }
        let cache = CoverCache(library: server, directory: nil)
        let found = await withTaskGroup(of: Bool.self) { group in
            for _ in 0..<12 {
                group.addTask { if case .found = await cache.cover("/t/1", pixels: 300) { true } else { false } }
            }
            return await group.reduce(0) { $0 + ($1 ? 1 : 0) }
        }
        #expect(found == 12)
        #expect(server.calls == ["/t/1"])
    }

    @Test("A cover the server doesn't have is missing, and isn't asked for again")
    func notFoundIsMissing() async {
        let server = CoverServer()
        server.state.withLock { $0.notFound = ["/t/gone"] }
        let cache = CoverCache(library: server, directory: nil)
        guard case .missing = await cache.cover("/t/gone", pixels: 100) else {
            Issue.record("expected missing")
            return
        }
        guard case .missing = await cache.cover("/t/gone", pixels: 100) else {
            Issue.record("expected missing")
            return
        }
        guard case .missing = await cache.cover(nil, pixels: 100) else {
            Issue.record("expected missing")
            return
        }
        #expect(server.calls == ["/t/gone"])
    }

    @Test("Offline, a cover is unavailable and asked for again next time")
    func offlineIsRetried() async {
        let server = CoverServer()
        server.state.withLock { $0.offline = true }
        let cache = CoverCache(library: server, directory: nil)
        guard case .unavailable = await cache.cover("/t/1", pixels: 100) else {
            Issue.record("expected unavailable")
            return
        }
        server.state.withLock { $0.offline = false }
        #expect(image(await cache.cover("/t/1", pixels: 100)) != nil)
        #expect(server.calls.count == 2)
    }

    @Test("The dominant colour is measured once and kept on disk")
    func dominantColourPersists() async throws {
        let folder = TemporaryDirectory()
        let server = CoverServer()
        let cache = CoverCache(library: server, directory: folder.url)
        guard case .found(_, let dominant?) = await cache.cover("/t/1", pixels: 100) else {
            Issue.record("expected a cover with a colour")
            return
        }
        #expect(close(dominant, CoverServer.red))
        await cache.flush()

        let reopened = CoverCache(library: CoverServer(), directory: folder.url)
        let kept = try #require(await reopened.dominantColour("/t/1"))
        #expect(close(kept, dominant, tolerance: 1 / 255))
    }

    @Test("The missing-cover fallback draws a sleeve in the album's colour")
    func missingCoverFallback() async throws {
        let server = CoverServer()
        server.state.withLock { $0.notFound = ["/t/gone"] }
        let cache = CoverCache(library: server, directory: nil)
        let plex = try #require(CoverColour(hex: "2f5d50"))

        let lost = try #require(await cache.artwork(
            for: CoverSubject(id: "9", thumb: "/t/gone", artist: "Paper Owls", title: "Low Tide", plexColour: plex),
            pixels: 300))
        #expect(lost.isGenerated)
        #expect(lost.spine == plex)
        #expect(lost.image.width == 300)
        let lostDominant = try #require(CoverColour.dominant(in: lost.image))
        #expect(close(lostDominant, plex))

        let none = try #require(await cache.artwork(
            for: CoverSubject(id: "10", thumb: nil, artist: "Paper Owls", title: "No Art", plexColour: nil),
            pixels: 120))
        #expect(none.isGenerated)
        #expect(none.spine == SpineColour.generated(for: "10"))

        let found = try #require(await cache.artwork(
            for: CoverSubject(id: "11", thumb: "/t/here", artist: "A", title: "B", plexColour: nil), pixels: 100))
        #expect(!found.isGenerated)
        #expect(close(found.spine, CoverServer.red))
    }

    @Test("Offline, there is no artwork, so the placeholder stays")
    func offlineArtworkIsNil() async {
        let server = CoverServer()
        server.state.withLock { $0.offline = true }
        let cache = CoverCache(library: server, directory: nil)
        let artwork = await cache.artwork(
            for: CoverSubject(id: "1", thumb: "/t/1", artist: "A", title: "B", plexColour: nil), pixels: 100)
        #expect(artwork == nil)
    }
}

@Suite("Spine colour")
struct SpineColourTests {
    @Test("Plex's top-left colour wins over the cover's dominant colour")
    func ultraBlurPreferred() throws {
        let plex = CoverColors(topLeft: "14213d", topRight: "e5e5e5", bottomRight: "fca311", bottomLeft: "000000")
        let dominant = CoverColour(red: 1, green: 0, blue: 0)
        #expect(SpineColour.pick(plex: plex, dominant: dominant) == CoverColour(hex: "14213d"))
        #expect(SpineColour.pick(plex: nil as CoverColors?, dominant: dominant) == dominant)
        let broken = CoverColors(topLeft: "nope", topRight: "", bottomRight: "", bottomLeft: "")
        #expect(SpineColour.pick(plex: broken, dominant: dominant) == dominant)
        let wire = PlexUltraBlurColors(topLeft: "f4f1de", topRight: "", bottomRight: "", bottomLeft: "")
        #expect(SpineColour.pick(plex: wire, dominant: nil) == CoverColour(hex: "f4f1de"))
    }

    @Test("The ink follows SpineInk: dark on light spines, white on dark ones")
    func inkFollowsSpineInk() throws {
        #expect(try #require(CoverColour(hex: "f4f1de")).ink == .dark)
        #expect(try #require(CoverColour(hex: "14213d")).ink == .light)
        let navy = try #require(CoverColour(hex: "14213d"))
        let sleeve = GeneratedCover.missing(id: "1", colour: navy, artist: "A", title: "B")
        #expect(sleeve.ink == .inkLight)
    }

    @Test("A generated colour is the same every time")
    func generatedIsStable() {
        #expect(SpineColour.generated(for: "1042") == SpineColour.generated(for: "1042"))
        let colours = Set((0..<40).map { SpineColour.generated(for: "album\($0)") })
        #expect(colours.count > 4)
    }

    @Test("Hex round-trips, and anything but six hex digits is refused")
    func hex() {
        #expect(CoverColour(hex: "1f45c2")?.hex == "1f45c2")
        #expect(CoverColour(hex: "#1f45c2") == nil)
        #expect(CoverColour(hex: "12345") == nil)
        #expect(CoverColour(hex: "+12345") == nil)
    }
}

@Suite("Dominant colour")
struct DominantColourTests {
    private func image(_ fill: (CGContext) -> Void) throws -> CGImage {
        let context = try #require(CGContext(
            data: nil, width: 100, height: 100, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        fill(context)
        return try #require(context.makeImage())
    }

    @Test("The colour covering most of the image wins, not the average")
    func largestAreaWins() throws {
        let picture = try image { context in
            context.setFillColor(CGColor(srgbRed: 0.1, green: 0.2, blue: 0.7, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 100, height: 100))
            context.setFillColor(CGColor(srgbRed: 0.95, green: 0.7, blue: 0.2, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 100, height: 35))
        }
        let dominant = try #require(CoverColour.dominant(in: picture))
        #expect(close(dominant, CoverColour(red: 0.1, green: 0.2, blue: 0.7)))
    }

    @Test("A sleeve drawn for a missing cover reads as its colour, whatever its motif")
    func missingSleeveReadsAsItsColour() throws {
        let colour = try #require(CoverColour(hex: "bc4749"))
        // Keys that between them pick every motif.
        let ids = GeneratedCover.Motif.allCases.compactMap { motif in
            (0..<200).map { "album\($0)" }.first { GeneratedCover.motif(for: $0) == motif }
        }
        #expect(ids.count == GeneratedCover.Motif.allCases.count)
        for id in ids {
            let sleeve = GeneratedCover.missing(id: id, colour: colour, artist: "Paper Owls", title: "Low Tide")
            let drawn = try #require(sleeve.image(size: 200))
            let dominant = try #require(CoverColour.dominant(in: drawn))
            #expect(close(dominant, colour), "\(sleeve.motif)")
        }
    }

    @Test("Transparent pixels don't count")
    func transparentIgnored() throws {
        let picture = try image { context in
            context.clear(CGRect(x: 0, y: 0, width: 100, height: 100))
            context.setFillColor(CGColor(srgbRed: 0.2, green: 0.6, blue: 0.3, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 30, height: 30))
        }
        let dominant = try #require(CoverColour.dominant(in: picture))
        #expect(close(dominant, CoverColour(red: 0.2, green: 0.6, blue: 0.3)))
        let empty = try image { $0.clear(CGRect(x: 0, y: 0, width: 100, height: 100)) }
        #expect(CoverColour.dominant(in: empty) == nil)
    }
}

/// Within `tolerance` on every channel: drawing and resampling move colours by a step or two.
func close(_ a: CoverColour, _ b: CoverColour, tolerance: Double = 0.03) -> Bool {
    abs(a.red - b.red) <= tolerance && abs(a.green - b.green) <= tolerance && abs(a.blue - b.blue) <= tolerance
}
