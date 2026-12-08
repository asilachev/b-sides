import BSidesDemo
import Foundation
import Testing

@testable import BSidesKit

/// #69: the Mac inspector lists an album's tracks from the library cache when the server can't be
/// reached, says so, and says when the cache doesn't have them yet.
extension ConnectModelTests {
    /// The first album of the open library.
    func firstAlbum(_ model: ConnectModel) throws -> String {
        guard case .ready(let loaded) = model.phase else {
            Issue.record("Expected the shelf, got \(model.phase)")
            throw CancellationError()
        }
        return try #require(loaded.albums.first?.id)
    }

    @Test("An album's tracks come from the server, and the library cache keeps them")
    func tracksFromServer() async throws {
        let world = World()
        let model = world.model()
        await model.start()
        try await signInAndOpenTapes(model)
        let album = try firstAlbum(model)
        #expect(await model.cachedTracks(album: album) == nil)

        let listed = try await model.tracks(album: album)
        let expected = try await DemoPlexLibrary().tracks(album: album).map(Track.init)
        #expect(listed == AlbumTracks(tracks: expected, isOffline: false))
        #expect(!expected.isEmpty)
        #expect(await model.cachedTracks(album: album) == expected)
    }

    @Test("Offline, an album's tracks come from the library cache, marked offline")
    func tracksOffline() async throws {
        let world = World()
        let first = world.model()
        await first.start()
        try await signInAndOpenTapes(first)
        let album = try firstAlbum(first)
        let online = try await first.tracks(album: album)

        // Relaunched with no connection: the shelf opens from the cache and the server is never
        // reached.
        world.network.route(DemoServer.resourcesURL, .offline)
        world.serverGoesOffline()
        let relaunched = world.model()
        await relaunched.start()
        await relaunched.refresh()
        #expect(relaunched.library == nil)

        #expect(await relaunched.cachedTracks(album: album) == online.tracks)
        #expect(try await relaunched.tracks(album: album) == AlbumTracks(tracks: online.tracks, isOffline: true))
    }

    @Test("Offline, an album whose tracks were never cached fails, for the inspector to say so")
    func tracksNeverCached() async throws {
        let world = World()
        let first = world.model()
        await first.start()
        try await signInAndOpenTapes(first)
        let album = try firstAlbum(first)

        world.network.route(DemoServer.resourcesURL, .offline)
        world.serverGoesOffline()
        let relaunched = world.model()
        await relaunched.start()
        await relaunched.refresh()

        #expect(await relaunched.cachedTracks(album: album) == nil)
        await #expect(throws: PlexError.serverUnreachable) { try await relaunched.tracks(album: album) }
    }

    @Test("A reached server that fails the track list, with nothing cached, passes its error on")
    func trackRequestFails() async throws {
        var world = World()
        world.makeLibrary = { _ in TracksDownLibrary() }
        let model = world.model()
        await model.start()
        try await signInAndOpenTapes(model)
        let album = try firstAlbum(model)
        #expect(model.library != nil)
        await #expect(throws: PlexError.serverUnreachable) { try await model.tracks(album: album) }
    }
}

/// The demo library with a server that lists everything but tracks, as when it drops mid-browse.
private struct TracksDownLibrary: PlexLibrary {
    let demo = DemoPlexLibrary()

    func sections() async throws -> [PlexSection] { try await demo.sections() }

    func artists(section: String, start: Int, size: Int) async throws -> PlexPage<PlexArtist> {
        try await demo.artists(section: section, start: start, size: size)
    }

    func albums(section: String, start: Int, size: Int) async throws -> PlexPage<PlexAlbum> {
        try await demo.albums(section: section, start: start, size: size)
    }

    func ratingKeys(section: String, kind: PlexItemKind) async throws -> [String] {
        try await demo.ratingKeys(section: section, kind: kind)
    }

    func tracks(album ratingKey: String) async throws -> [PlexTrack] {
        throw PlexError.serverUnreachable
    }

    func cover(_ thumb: String, size: Int) async throws -> Data { try await demo.cover(thumb, size: size) }
}
