import AVFoundation
import BSidesDemo
import Foundation
import Testing

@testable import BSidesKit

/// #43: the sources the app's player asks for each track. A fake network stands in for the Plex
/// server; the demo writes its made-up audio to a temporary folder.
@Suite("Track sources")
struct PlaybackSourceTests {
    static let trackJSON = """
        {"MediaContainer":{"size":1,"Metadata":[
          {"ratingKey":"501","title":"Harbour Lights","parentTitle":"Night Ferry",
           "grandparentTitle":"The Paper Lanterns","duration":200000,
           "Media":[{"container":"flac","audioCodec":"flac",
             "Part":[{"key":"/library/parts/901/1700000000/file.flac","container":"flac"}]}]}
        ]}}
        """

    static func network(trackJSON: String = trackJSON) -> FakePlexNetwork {
        let network = DemoServer.network()
        network.route(DemoServer.local + "/library/metadata/501", .json(200, trackJSON))
        return network
    }

    @Test("A Plex track streams its file from the connection that answers, with the server's token")
    func plexTrackStreamsDirectly() async throws {
        let network = Self.network()
        let source = PlexTrackSource(
            connection: DemoServer.connection(on: network), catalog: TrackCatalog())

        let track = try await source.track(for: "501")

        #expect(track.title == "Harbour Lights")
        #expect(track.artist == "The Paper Lanterns")
        #expect(track.album == "Night Ferry")
        #expect(track.duration == 200)
        let components = try #require(URLComponents(url: track.streamURL, resolvingAgainstBaseURL: false))
        #expect(components.host == "192-168-1-20.demo.plex.direct")
        #expect(components.path == "/library/parts/901/1700000000/file.flac")
        // The token goes in the header, never in the URL (#187).
        #expect(components.queryItems == nil)
        #expect(!track.streamURL.absoluteString.contains(DemoServer.serverToken))
        #expect(track.streamHeaders.fields["X-Plex-Token"] == DemoServer.serverToken)
        #expect(track.streamRequest.value(forHTTPHeaderField: "X-Plex-Token") == DemoServer.serverToken)
        #expect(!"\(track)".contains(DemoServer.serverToken))
    }

    @Test("A Plex track in a format the player can't open streams from the transcoder")
    func plexTrackTranscodes() async throws {
        let ogg = Self.trackJSON
            .replacingOccurrences(of: #""container":"flac","audioCodec":"flac""#, with: #""container":"ogg","audioCodec":"vorbis""#)
            .replacingOccurrences(of: #""container":"flac"}"#, with: #""container":"ogg"}"#)
        let source = PlexTrackSource(
            connection: DemoServer.connection(on: Self.network(trackJSON: ogg)), catalog: TrackCatalog())

        let url = try await source.track(for: "501").streamURL

        #expect(url.path() == "/music/:/transcode/universal/start.m3u8")
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(query.contains(URLQueryItem(name: "path", value: "/library/metadata/501")))
        #expect(query.contains(URLQueryItem(name: "X-Plex-Client-Identifier", value: Demo.identity.clientIdentifier)))
        #expect(!url.absoluteString.contains(DemoServer.serverToken))
    }

    @Test("A track the app already listed starts without asking the server for its details")
    func catalogSkipsMetadata() async throws {
        let network = Self.network()
        let catalog = TrackCatalog()
        await catalog.remember([
            TrackInfo(
                ratingKey: "777", title: "Lantern Song", artist: "The Paper Lanterns",
                album: "Night Ferry", duration: 180,
                part: PlexStream.Part(key: "/library/parts/777/1/file.mp3", container: "mp3", audioCodec: "mp3")),
        ])
        let source = PlexTrackSource(connection: DemoServer.connection(on: network), catalog: catalog)

        let track = try await source.track(for: "777")

        #expect(track.title == "Lantern Song")
        #expect(track.streamURL.path() == "/library/parts/777/1/file.mp3")
        #expect(!network.requests.contains { $0.url?.path().hasPrefix("/library/metadata") == true })
    }

    @Test("A Plex track with no file can't play")
    func plexTrackWithoutFile() async throws {
        let bare = #"{"MediaContainer":{"size":1,"Metadata":[{"ratingKey":"501","title":"Gone"}]}}"#
        let source = PlexTrackSource(
            connection: DemoServer.connection(on: Self.network(trackJSON: bare)), catalog: TrackCatalog())

        await #expect(throws: PlexError.self) { try await source.track(for: "501") }
    }

    @Test("With no library open, the player's source says so")
    func routingWithoutLibrary() async throws {
        let router = RoutingTrackSource()
        await #expect(throws: PlaybackUnavailable.noLibrary) { try await router.track(for: "501") }
        await router.use(PlayerTests.FakeSource())
        #expect(try await router.track(for: "501").item == "501")
    }

    // MARK: The demo

    @Test("A demo track plays a small made-up file as long as the track, made once")
    func demoTrackPlaysGeneratedFile() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appending(path: "demo-audio-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = DemoPlexLibrary()
        let album = try #require(library.allAlbums.first)
        let first = try #require(try await library.tracks(album: album.ratingKey).first)
        let source = DemoTrackSource(library: library, catalog: TrackCatalog(), folder: folder)

        let track = try await source.track(for: first.ratingKey)

        #expect(track.title == first.title)
        #expect(track.album == album.title)
        #expect(track.streamURL.isFileURL)
        let expected = Double(try #require(first.duration)) / 1000
        let file = try AVAudioFile(forReading: track.streamURL)
        let seconds = Double(file.length) / file.fileFormat.sampleRate
        #expect(abs(seconds - expected) < 0.5)
        // About 4 KB a second: quiet ticks compress well.
        let size = try #require(try FileManager.default.attributesOfItem(atPath: track.streamURL.path())[.size] as? Int)
        #expect(Double(size) < expected * 6_000)

        let again = try await source.track(for: first.ratingKey)
        #expect(again.streamURL == track.streamURL)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path()).count == 1)
    }

    // MARK: Outbox files

    @Test("Sign-out's cleanup deletes every server's outbox and nothing else in the folder")
    func removeEveryOutbox() throws {
        let folder = FileManager.default.temporaryDirectory
            .appending(path: "outboxes-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FilePlexOutboxStore(url: folder.appending(path: "plex-outbox-a.json"))
            .save([PlexReport(.scrobble(ratingKey: "1"), date: .now)])
        try FilePlexOutboxStore(url: folder.appending(path: "plex-outbox-b.json")).save([])
        try Data("{}".utf8).write(to: folder.appending(path: "queue.json"))

        try FilePlexOutboxStore.removeEvery(in: folder)

        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path()) == ["queue.json"])
    }
}
