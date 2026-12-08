import BSidesDemo
import Foundation
import Testing

@testable import BSidesKit

/// The Lyrics and About tabs (#80): lyrics as Plex serves them, the current line of synced ones,
/// and where the text comes from.
@Suite("Lyrics and About")
struct LyricsTests {
    // MARK: Reading lyrics

    @Test("LRC reads as synced lines, in time order, with the offset applied")
    func lrc() throws {
        let text = """
            [ar:The Paper Lanterns]
            [offset:+500]
            [00:12.50]Count the windows on the morning train
            [00:20.00][01:10.00]Hold the line until the weather turns
            [00:30.25]

            [00:41.5]Paper boats along the gutter
            """
        let lyrics = try #require(Lyrics.parse(text))
        #expect(lyrics.isSynced)
        #expect(lyrics.lines.map(\.text) == [
            "Count the windows on the morning train", "Hold the line until the weather turns", "",
            "Paper boats along the gutter", "Hold the line until the weather turns",
        ])
        // A positive offset shows each line half a second sooner.
        #expect(lyrics.lines.map(\.start) == [12, 19.5, 29.75, 41, 69.5])
    }

    @Test("Enhanced LRC's word stamps are left out of the words")
    func enhancedLRC() throws {
        let lyrics = try #require(Lyrics.parse("[00:05.00]<00:05.00>Slow <00:05.40>down"))
        #expect(lyrics.lines == [Lyrics.Line(start: 5, text: "Slow down")])
    }

    @Test("Text without stamps reads as plain lyrics, with one pause between verses")
    func plain() throws {
        let lyrics = try #require(Lyrics.parse("First line\nSecond line\n\n\nThird line\n\n"))
        #expect(!lyrics.isSynced)
        #expect(lyrics.lines.map(\.text) == ["First line", "Second line", "", "Third line"])
        #expect(lyrics.currentLine(at: 30) == nil)
    }

    @Test("Plex's XML reads as synced lines from their start offsets, or plain without them")
    func xml() throws {
        let synced = """
            <?xml version="1.0" encoding="UTF-8"?>
            <MediaContainer size="1"><Lyrics timed="1">
            <Line startOffset="12000"><Span startOffset="12000" text="Meet me where"/><Span text=" the streetlights end"/></Line>
            <Line startOffset="18500"><Span text="We were only halfway home"/></Line>
            </Lyrics></MediaContainer>
            """
        let lyrics = try #require(Lyrics.parse(synced))
        #expect(lyrics.lines == [
            Lyrics.Line(start: 12, text: "Meet me where the streetlights end"),
            Lyrics.Line(start: 18.5, text: "We were only halfway home"),
        ])
        let untimed = #"<MediaContainer><Lyrics><Line><Span text="Golden hour"/></Line></Lyrics></MediaContainer>"#
        let plain = try #require(Lyrics.parse(untimed))
        #expect(plain.lines == [Lyrics.Line(start: nil, text: "Golden hour")])
    }

    @Test("No words at all is no lyrics")
    func empty() {
        #expect(Lyrics.parse("") == nil)
        #expect(Lyrics.parse("  \n\n ") == nil)
        #expect(Lyrics.parse("[ar:Someone]\n[00:10.00]") == nil)
    }

    @Test("The current line is the last one that started; none before the first")
    func currentLine() throws {
        let lyrics = try #require(Lyrics.parse("[00:10.00]One\n[00:20.00]Two\n[00:30.00]Three"))
        #expect(lyrics.currentLine(at: 5) == nil)
        #expect(lyrics.currentLine(at: 10) == 0)
        #expect(lyrics.currentLine(at: 29.9) == 1)
        #expect(lyrics.currentLine(at: 300) == 2)
    }

    // MARK: Plex

    @Test("A track's lyrics stream is found, timed before plain, with Plex's flags as numbers or text")
    func lyricsStream() throws {
        let json = """
            {"ratingKey":"t1","title":"Demo","Media":[{"Part":[{"key":"/library/parts/1/file.flac","Stream":[
            {"id":1,"streamType":2,"codec":"flac"},
            {"id":2,"streamType":4,"codec":"txt","timed":"0"},
            {"id":3,"streamType":4,"codec":"lrc","timed":"1","format":"lrc"}]}]}]}
            """
        let track = try JSONDecoder().decode(PlexTrack.self, from: Data(json.utf8))
        let part = try #require(track.media.first?.parts.first)
        #expect(part.lyricsStream?.id == 3)
        #expect(part.lyricsStream?.format == "lrc")
        #expect(TrackDetails(track).lyricsStream == 3)
        let flags = try JSONDecoder().decode(
            [PlexMediaStream].self,
            from: Data(#"[{"id":4,"streamType":4,"timed":true},{"id":5,"streamType":4,"timed":0}]"#.utf8))
        #expect(flags.map(\.timed) == [true, false])
    }

    @Test("Lyrics come from /library/streams/{id}, and again as XML when the plain file isn't served")
    func serverLyrics() async throws {
        let network = DemoServer.network()
        let url = DemoServer.local + "/library/streams/77"
        network.route(url, .json(200, "[00:01.00]Hello"))
        let library = PlexServerLibrary(connection: DemoServer.connection(on: network))
        #expect(try await library.lyrics(stream: 77) == "[00:01.00]Hello")
        #expect(network.requests.last?.url?.query()?.contains("format=xml") != true)

        network.route(url, .whenQuery("format=xml", .json(200, "<MediaContainer/>"), otherwise: .json(501, "")))
        #expect(try await library.lyrics(stream: 77) == "<MediaContainer/>")
        #expect(network.requests.last?.url?.query()?.contains("format=xml") == true)
    }

    @Test("A summary comes from the item's own metadata")
    func serverSummary() async throws {
        let network = DemoServer.network()
        network.route(
            DemoServer.local + "/library/metadata/265",
            .json(200, #"{"MediaContainer":{"size":1,"Metadata":[{"ratingKey":"265","summary":"Made up."}]}}"#))
        let library = PlexServerLibrary(connection: DemoServer.connection(on: network))
        #expect(try await library.summary(ratingKey: "265") == "Made up.")
    }

    // MARK: The demo and the store

    @Test("Demo tracks have made-up lyrics, synced and plain, and albums and artists summaries")
    func demoLyricsAndSummaries() async throws {
        let library = DemoPlexLibrary()
        var synced = 0
        var plain = 0
        for album in library.allAlbums.prefix(30) {
            for track in try await library.tracks(album: album.ratingKey) {
                guard let stream = track.media.first?.parts.first?.lyricsStream else { continue }
                let text = try #require(try await library.lyrics(stream: stream.id))
                let lyrics = try #require(Lyrics.parse(text))
                #expect(lyrics.isSynced == (stream.timed == true))
                if lyrics.isSynced { synced += 1 } else { plain += 1 }
            }
        }
        #expect(synced > 0 && plain > 0)
        let album = try #require(library.allAlbums.first { $0.parentTitle != "Various Artists" && $0.title != "" })
        #expect(try await library.summary(ratingKey: album.ratingKey)?.isEmpty == false)
        let artist = try #require(album.parentRatingKey)
        #expect(try await library.summary(ratingKey: artist)?.isEmpty == false)
    }

    @Test("The store reads a track's lyrics once, and says none for a track without")
    func storeLyrics() async throws {
        let library = DemoPlexLibrary()
        var withLyrics: PlexTrack?
        var without: PlexTrack?
        for album in library.allAlbums where withLyrics == nil || without == nil {
            for track in try await library.tracks(album: album.ratingKey) {
                if track.media.first?.parts.first?.lyricsStream != nil { withLyrics = withLyrics ?? track } else { without = without ?? track }
            }
        }
        let store = TrackDetailsStore(
            fetch: { try await library.track(ratingKey: $0) },
            lyrics: { try await library.lyrics(stream: $0) },
            summary: { try await library.summary(ratingKey: $0) })
        let lyricKey = try #require(withLyrics).ratingKey
        let plainKey = try #require(without).ratingKey
        let lyrics = await store.lyrics(for: lyricKey)
        #expect(lyrics?.lines.isEmpty == false)
        #expect(await store.lyrics(for: plainKey) == nil)
        #expect(await store.summary(for: "no-such-key") == nil)
    }
}
