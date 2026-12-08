import BSidesDemo
import Foundation
import Synchronization
import Testing

@testable import BSidesKit

/// Now Playing's format badge and the track's rating (#78).
@Suite("Track details")
struct TrackDetailsTests {
    // MARK: The badge

    @Test("Lossless shows bit depth and sample rate: FLAC 16/44.1 · DIRECT")
    func losslessBadge() {
        let format = TrackFormat(codec: "flac", bitDepth: 16, sampleRate: 44100, bitrate: 1011, delivery: .direct)
        #expect(format.badge == "FLAC 16/44.1 · DIRECT")
        let hiRes = TrackFormat(codec: "alac", bitDepth: 24, sampleRate: 96000, delivery: .direct)
        #expect(hiRes.badge == "ALAC 24/96 · DIRECT")
    }

    @Test("Lossy shows its bitrate: MP3 320 KBPS · DIRECT")
    func lossyBadge() {
        let format = TrackFormat(codec: "mp3", sampleRate: 44100, bitrate: 320, delivery: .direct)
        #expect(format.badge == "MP3 320 KBPS · DIRECT")
    }

    @Test("What's unknown is left out, and a transcoded track says so")
    func partialBadges() {
        #expect(TrackFormat(codec: "flac", sampleRate: 48000, delivery: .direct).badge == "FLAC 48 KHZ · DIRECT")
        #expect(TrackFormat(codec: "opus", delivery: .transcoded).badge == "OPUS · TRANSCODED")
        #expect(TrackFormat(codec: nil, delivery: .direct).badge == "DIRECT")
        #expect(TrackFormat(codec: "flac", bitDepth: 24, sampleRate: 88200, bitrate: 0, delivery: .direct).badge
            == "FLAC 24/88.2 · DIRECT")
    }

    @Test("Sample rates read in kHz without trailing zeros")
    func kilohertz() {
        #expect(TrackFormat.kilohertz(44100) == "44.1")
        #expect(TrackFormat.kilohertz(48000) == "48")
        #expect(TrackFormat.kilohertz(22050) == "22.05")
        #expect(TrackFormat.kilohertz(176_400) == "176.4")
    }

    @Test("The format comes from the track's audio stream and the player's own rule for direct play")
    func formatFromPlex() throws {
        let json = """
            {"ratingKey":"t1","title":"Demo","Media":[{"audioCodec":"flac","container":"flac","bitrate":900,
            "Part":[{"key":"/library/parts/1/file.flac","container":"flac",
            "Stream":[{"id":7,"streamType":2,"codec":"flac","bitDepth":24,"samplingRate":"96000"}]}]}]}
            """
        let track = try JSONDecoder().decode(PlexTrack.self, from: Data(json.utf8))
        let format = try #require(TrackFormat(track))
        #expect(format == TrackFormat(codec: "flac", bitDepth: 24, sampleRate: 96000, bitrate: 900, delivery: .direct))

        let ogg = """
            {"ratingKey":"t2","title":"Demo","Media":[{"audioCodec":"vorbis","container":"ogg","bitrate":192,
            "Part":[{"key":"/library/parts/2/file.ogg"}]}]}
            """
        let transcoded = try #require(TrackFormat(try JSONDecoder().decode(PlexTrack.self, from: Data(ogg.utf8))))
        #expect(transcoded.badge == "VORBIS 192 KBPS · TRANSCODED")
    }

    @Test("A stream with an odd format field still decodes, without it")
    func lenientStream() throws {
        let json = #"{"id":"9","streamType":2,"bitDepth":"lots","codec":5}"#
        let stream = try JSONDecoder().decode(PlexMediaStream.self, from: Data(json.utf8))
        #expect(stream.id == 9)
        #expect(stream.bitDepth == nil)
        #expect(stream.codec == nil)
    }

    // MARK: Rating

    @Test("Plex's 0–10 rating is five stars, and stars go back to the same rating")
    func ratingRoundTrip() {
        #expect(TrackRating.stars(plexRating: nil) == nil)
        #expect(TrackRating.stars(plexRating: -1) == nil)
        #expect(TrackRating.stars(plexRating: 0) == 0)
        #expect(TrackRating.stars(plexRating: 7) == 3.5)
        #expect(TrackRating.stars(plexRating: 10) == 5)
        for halves in 0...10 {
            let stars = Double(halves) / 2
            #expect(TrackRating.stars(plexRating: TrackRating.plexRating(stars: stars)) == stars)
        }
    }

    @Test("A click sets that many stars, and a click on the rating it has clears it")
    func clickingStars() {
        #expect(TrackRating.clicked(4, current: nil) == 4)
        #expect(TrackRating.clicked(2, current: 4) == 2)
        #expect(TrackRating.clicked(4, current: 4) == nil)
        #expect(TrackRating.clicked(3, current: 3.5) == 3)
    }

    // MARK: The store

    @Test("Details are fetched once per track, and the rating the user sets wins")
    func storeFetchesOnce() async throws {
        let library = DemoPlexLibrary()
        let rated = try #require(try await Self.demoTracks(library).first { $0.userRating != nil })
        let calls = Mutex(0)
        let store = TrackDetailsStore { key in
            calls.withLock { $0 += 1 }
            return try await library.track(ratingKey: key)
        }
        let details = try #require(await store.details(for: rated.ratingKey))
        #expect(details.stars == TrackRating.stars(plexRating: rated.userRating))
        #expect(details.format?.delivery == .direct)
        #expect(details.format?.badge.hasSuffix(" · DIRECT") == true)
        await store.setStars(nil, for: rated.ratingKey)
        #expect(await store.details(for: rated.ratingKey)?.stars == nil)
        await store.setStars(2, for: rated.ratingKey)
        #expect(await store.details(for: rated.ratingKey)?.stars == 2)
        #expect(calls.withLock { $0 } == 1)
        #expect(await store.details(for: "no-such-track") == nil)
    }

    @Test("Every demo track has a format with its codec, and some carry a rating")
    func demoTracksHaveDetails() async throws {
        let tracks = try await Self.demoTracks(DemoPlexLibrary())
        let formats = tracks.compactMap(TrackFormat.init)
        #expect(formats.count == tracks.count)
        #expect(formats.allSatisfy { $0.codec != nil && $0.sampleRate != nil })
        #expect(tracks.contains { $0.userRating != nil })
    }

    private static func demoTracks(_ library: DemoPlexLibrary) async throws -> [PlexTrack] {
        var tracks: [PlexTrack] = []
        for album in library.allAlbums { tracks += try await library.tracks(album: album.ratingKey) }
        return tracks
    }
}
