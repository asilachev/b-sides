import Foundation
import MediaPlayer
import Testing

@testable import BSidesKit

/// docs/plan.md → #9: play the file when AVFoundation can, else ask the server to transcode.
@Suite("Plex stream")
struct PlexStreamTests {
    let server = PlexStream.Server(
        url: URL(string: "https://192-0-2-1.demo.plex.direct:32400")!,
        token: PlexToken("demo-token-5f2c"), clientIdentifier: "demo-client"
    )

    private func stream(container: String?, codec: String?) -> PlexStream {
        PlexStream.make(
            ratingKey: "301",
            part: .init(key: "/library/parts/301/1681152176/file", container: container, audioCodec: codec),
            server: server
        )
    }

    @Test(
        "FLAC, ALAC, AAC and MP3 play directly",
        arguments: [
            ("flac", "flac"), ("mp4", "alac"), ("m4a", "alac"), ("mp4", "aac"), ("m4a", "aac"),
            ("aac", "aac"), ("mp3", "mp3"), ("FLAC", "FLAC"), ("mp3", nil),
        ] as [(String, String?)]
    )
    func directPlay(container: String, codec: String?) {
        guard case .direct = stream(container: container, codec: codec) else {
            Issue.record("\(container)/\(codec ?? "-") should play directly")
            return
        }
    }

    @Test(
        "Formats AVFoundation can't play go to the transcoder",
        arguments: [
            ("ogg", "vorbis"), ("ogg", "opus"), ("ogg", "flac"), ("wma", "wmav2"), ("ape", "ape"),
            ("dsf", "dsd"), ("mp4", "opus"), (nil, "flac"), (nil, nil),
        ] as [(String?, String?)]
    )
    func transcode(container: String?, codec: String?) {
        guard case .transcode = stream(container: container, codec: codec) else {
            Issue.record("\(container ?? "-")/\(codec ?? "-") should transcode")
            return
        }
    }

    @Test("Direct play is the part's path on the server, with no token in the URL")
    func directURL() {
        let url = stream(container: "flac", codec: "flac").url
        #expect(
            url.absoluteString
                == "https://192-0-2-1.demo.plex.direct:32400/library/parts/301/1681152176/file"
        )
    }

    @Test("The stream's token goes in the X-Plex-Token header, which prints no value")
    func tokenInHeader() {
        let headers = PlexStream.headers(server: server)
        #expect(headers.fields == ["X-Plex-Token": "demo-token-5f2c"])
        let request = headers.request(for: stream(container: "flac", codec: "flac").url)
        #expect(request.value(forHTTPHeaderField: "X-Plex-Token") == "demo-token-5f2c")
        #expect(request.url?.absoluteString.contains("demo-token-5f2c") == false)
        #expect(!"\(headers)".contains("demo-token-5f2c"))
        #expect(!String(reflecting: headers).contains("demo-token-5f2c"))
        var dumped = ""
        dump(headers, to: &dumped)
        #expect(!dumped.contains("demo-token-5f2c"))
    }

    @Test("A file on disk is asked for with no headers")
    func fileTakesNoHeaders() {
        let file = URL(filePath: "/tmp/bsides-demo/1.flac")
        let request = PlexStream.headers(server: server).request(for: file)
        #expect(request.allHTTPHeaderFields?.isEmpty ?? true)
    }

    @Test("A server behind a proxy path keeps its path")
    func proxyPath() {
        let proxied = PlexStream.Server(
            url: URL(string: "https://demo.example/plex/")!, token: PlexToken("t"), clientIdentifier: "c"
        )
        let url = PlexStream.directURL(
            part: .init(key: "/library/parts/1/2/file.mp3", container: "mp3", audioCodec: "mp3"),
            server: proxied
        )
        #expect(url.absoluteString == "https://demo.example/plex/library/parts/1/2/file.mp3")
    }

    @Test("The transcode URL asks for HLS with AAC for the track, with no token in it")
    func transcodeURL() throws {
        let session = UUID()
        let url = PlexStream.transcodeURL(ratingKey: "301", server: server, sessionID: session)
        #expect(url.path() == "/music/:/transcode/universal/start.m3u8")
        let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        let query = Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
        #expect(query["path"] == "/library/metadata/301")
        #expect(query["protocol"] == "hls")
        #expect(query["transcodeSessionId"] == session.uuidString)
        #expect(query["X-Plex-Client-Identifier"] == "demo-client")
        #expect(query["X-Plex-Token"] == nil)
        #expect(!url.absoluteString.contains("demo-token-5f2c"))
        // The profile's own `&` and `=` must stay inside its value.
        #expect(query["X-Plex-Client-Profile-Extra"]?.contains("audioCodec=aac") == true)
        #expect(query["context"] == nil)
    }

    @Test("A track's first media and part decide its stream")
    func partFromTrack() throws {
        let json = """
            {"ratingKey": "301", "title": "Harbour Lights", "Media": [{"container": "flac",
            "audioCodec": "flac", "Part": [{"key": "/library/parts/301/1/file.flac"}]}]}
            """
        let track = try JSONDecoder().decode(PlexTrack.self, from: Data(json.utf8))
        let part = try #require(PlexStream.Part(track))
        #expect(part == .init(key: "/library/parts/301/1/file.flac", container: "flac", audioCodec: "flac"))
        let bare = try JSONDecoder().decode(
            PlexTrack.self, from: Data(#"{"ratingKey": "302", "title": "Silent"}"#.utf8)
        )
        #expect(PlexStream.Part(bare) == nil)
    }

    @Test("Redaction hides the token wherever it appears")
    func redaction() {
        let url = stream(container: "flac", codec: "flac").url
        #expect(!PlexToken.redacting(url).contains("demo-token-5f2c"))
        #expect(
            PlexToken.redacting("GET /a?x=1&X-Plex-Token=abc123&y=2 and x-plex-token%3Dabc123 failed")
                == "GET /a?x=1&X-Plex-Token=<redacted>&y=2 and x-plex-token%3D<redacted> failed"
        )
    }
}

@MainActor
@Suite("Now Playing")
struct NowPlayingTests {
    private let track = PlayableTrack(
        item: "a1", title: "Harbour Lights", artist: "The Paper Lanterns", album: "Night Ferry",
        duration: 200, streamURL: URL(string: "https://demo.example/a1")!
    )

    @Test("Now Playing shows the track, its length and where playback is")
    func info() throws {
        let info = try #require(
            NowPlaying.info(for: .init(track: track, status: .playing, elapsed: 12, duration: 200))
        )
        #expect(info[MPMediaItemPropertyTitle] as? String == "Harbour Lights")
        #expect(info[MPMediaItemPropertyArtist] as? String == "The Paper Lanterns")
        #expect(info[MPMediaItemPropertyAlbumTitle] as? String == "Night Ferry")
        #expect(info[MPMediaItemPropertyPlaybackDuration] as? Double == 200)
        #expect(info[MPNowPlayingInfoPropertyElapsedPlaybackTime] as? Double == 12)
        #expect(info[MPNowPlayingInfoPropertyPlaybackRate] as? Double == 1)
    }

    @Test("Paused shows a playback rate of zero, and nothing loaded shows nothing")
    func pausedAndEmpty() {
        let paused = NowPlaying.info(for: .init(track: track, status: .paused, elapsed: 12, duration: 200))
        #expect(paused?[MPNowPlayingInfoPropertyPlaybackRate] as? Double == 0)
        #expect(NowPlaying.info(for: .init(track: nil, status: .stopped, elapsed: 0, duration: nil)) == nil)
    }

    @Test("Now Playing updates on a seek, not on every tick of playback")
    func updatesOnSeek() {
        let playing = NowPlaying.Snapshot(track: track, status: .playing, elapsed: 10, duration: 200)
        var tick = playing
        tick.elapsed = 10.5
        var seek = playing
        seek.elapsed = 120
        var paused = playing
        paused.status = .paused
        #expect(!NowPlaying.needsUpdate(from: playing, to: tick))
        #expect(NowPlaying.needsUpdate(from: playing, to: seek))
        #expect(NowPlaying.needsUpdate(from: playing, to: paused))
        #expect(NowPlaying.needsUpdate(from: nil, to: playing))
    }

    @Test("The system's controls show and set shuffle and repeat (#77)")
    func shuffleAndRepeatForTheSystem() {
        #expect(NowPlaying.shuffleType(true) == .items)
        #expect(NowPlaying.shuffleType(false) == .off)
        for mode in PlayQueue<String>.RepeatMode.allCases {
            #expect(NowPlaying.repeatMode(NowPlaying.repeatType(mode)) == mode)
        }
        let playing = NowPlaying.Snapshot(track: track, status: .playing, elapsed: 10, duration: 200)
        var shuffled = playing
        shuffled.isShuffled = true
        var repeating = playing
        repeating.repeatMode = .one
        #expect(NowPlaying.needsUpdate(from: playing, to: shuffled))
        #expect(NowPlaying.needsUpdate(from: playing, to: repeating))
    }
}
