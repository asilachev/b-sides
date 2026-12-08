import Testing

@testable import BSidesKit

/// What the Mac's album card says about an album (#151).
@Suite("Album card facts")
struct AlbumCardFactsTests {
    private func track(
        _ id: String, disc: Int? = nil, duration: Double? = 240, codec: String? = "flac", bitrate: Int? = nil
    ) -> Track {
        Track(id: id, title: id, discNumber: disc, duration: duration, codec: codec, bitrate: bitrate)
    }

    @Test("The facts line names the year, genre, label and format, leaving out what's missing")
    func metaLine() {
        let tracks = [track("a"), track("b")]
        #expect(
            AlbumCardFacts.meta(year: 1994, genre: "Trip-hop", label: "Go! Beat", tracks: tracks)
                == "1994 · TRIP-HOP · GO! BEAT · FLAC")
        #expect(AlbumCardFacts.meta(year: nil, genre: nil, label: "", tracks: []) == "")
        #expect(AlbumCardFacts.meta(year: 2001, genre: nil, label: nil, tracks: []) == "2001")
    }

    @Test("Lossless files read by codec, lossy ones with their bitrate when it's the same")
    func format() {
        #expect(AlbumCardFacts.format(of: [track("a", codec: "alac")]) == "ALAC")
        #expect(AlbumCardFacts.format(of: [track("a", codec: "mp3", bitrate: 320), track("b", codec: "mp3", bitrate: 320)])
            == "MP3 320 KBPS")
        #expect(AlbumCardFacts.format(of: [track("a", codec: "mp3", bitrate: 320), track("b", codec: "mp3", bitrate: 192)])
            == "MP3")
        #expect(AlbumCardFacts.format(of: [track("a", codec: nil)]) == nil)
        #expect(AlbumCardFacts.format(of: []) == nil)
    }

    @Test("Mixed files list every codec, the commonest first")
    func mixedFormat() {
        let tracks = [track("a", codec: "mp3"), track("b", codec: "flac"), track("c", codec: "FLAC")]
        #expect(AlbumCardFacts.format(of: tracks) == "FLAC + MP3")
    }

    @Test("The length counts discs, tracks and minutes, and hours past the hour")
    func length() {
        #expect(AlbumCardFacts.length(of: (1...12).map { track("\($0)") }) == "12 TRACKS · 48 MIN")
        let double = (1...23).map { track("\($0)", disc: $0 <= 12 ? 1 : 2) }
        #expect(AlbumCardFacts.length(of: double) == "2 DISCS · 23 TRACKS · 1 HR 32 MIN")
        #expect(AlbumCardFacts.length(of: [track("a", duration: 20)]) == "1 TRACK · 1 MIN")
    }

    @Test("A track without a length leaves the length out rather than reading short")
    func unknownLength() {
        #expect(AlbumCardFacts.length(of: [track("a"), track("b", duration: nil)]) == "2 TRACKS")
    }

    @Test("Tracks group by disc only when there are several discs")
    func discs() {
        let single = [track("a", disc: 1), track("b", disc: 1)]
        #expect(AlbumCardFacts.discs(single).map(\.number) == [nil])
        #expect(AlbumCardFacts.discs(single).first?.tracks.count == 2)
        let double = [track("a", disc: 1), track("b", disc: 1), track("c", disc: 2)]
        #expect(AlbumCardFacts.discs(double).map(\.number) == [1, 2])
        #expect(AlbumCardFacts.discs(double).map(\.tracks.count) == [2, 1])
        #expect(AlbumCardFacts.discs([]).isEmpty)
    }
}
