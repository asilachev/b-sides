import Foundation
import Testing

@testable import BSidesKit

/// #70: the Mac inspector as Now Playing: the scrubber's times, the album's songs (#98, #193) and
/// which pane the inspector shows.
@Suite("Now Playing display")
struct NowPlayingDisplayTests {
    // MARK: The scrubber

    @Test("The scrubber shows elapsed and the time left with a minus sign")
    func scrubberTimes() {
        let times = PlaybackTimes(elapsed: 95.6, duration: 251.2)
        #expect(times.elapsedText == "1:35")
        #expect(times.remainingText == "\u{2212}2:36")
    }

    @Test("Without a known length the scrubber sits at the start and shows no time left")
    func scrubberWithoutDuration() {
        let times = PlaybackTimes(elapsed: 12, duration: nil)
        #expect(times.fraction == 0)
        #expect(times.remainingText == nil)
        #expect(times.seconds(atFraction: 0.5) == nil)
    }

    @Test("The scrubber's position stays between the start and the end")
    func scrubberFractionClamps() {
        #expect(PlaybackTimes(elapsed: 50, duration: 200).fraction == 0.25)
        #expect(PlaybackTimes(elapsed: 260, duration: 200).fraction == 1)
        #expect(PlaybackTimes(elapsed: -3, duration: 200).fraction == 0)
    }

    @Test("Dragging the scrubber seeks to that part of the track, never outside it")
    func scrubberSeekTarget() {
        let times = PlaybackTimes(elapsed: 0, duration: 200)
        #expect(times.seconds(atFraction: 0.5) == 100)
        #expect(times.seconds(atFraction: 1.4) == 200)
        #expect(times.seconds(atFraction: -1) == 0)
        #expect(times.scrubbed(to: 0.75).elapsedText == "2:30")
    }

    @Test("Times from an hour on show hours")
    func longTimes() {
        #expect(PlaybackTimes.format(3_725) == "1:02:05")
        #expect(PlaybackTimes.format(59.9) == "0:59")
        #expect(PlaybackTimes.format(.nan) == "0:00")
    }

    // MARK: The album's songs

    @Test("Now Playing lists only the album's songs, not what the user queued")
    func nowPlayingListLeavesOutTheQueue() {
        var queue = PlayQueue<String>()
        queue.play(["s1", "s2", "s3", "s4"], startingAt: 1)
        queue.addToQueue(["q1", "q2"])
        let list = NowPlayingList(queue)
        #expect(list.rows.map(\.item) == ["s1", "s2", "s3", "s4"])
        #expect(list.items == ["s1", "s2", "s3", "s4"])
        #expect(list.rest.map(\.item) == ["s3", "s4"])
        // The queue itself still plays what the user queued next.
        #expect(queue.upNext.map(\.item) == ["q1", "q2"])
    }

    @Test("The album lists every track in order, played ones included, the current one marked")
    func nowPlayingListWholeAlbum() {
        var queue = PlayQueue<String>()
        queue.play(["s1", "s2", "s3", "s4"], startingAt: 2)
        let list = NowPlayingList(queue)
        #expect(list.rows.map(\.item) == ["s1", "s2", "s3", "s4"])
        #expect(list.rows.map(\.position) == [1, 2, 3, 4])
        #expect(list.rows.map(\.state) == [.played, .played, .current, .upcoming])
        #expect(list.current?.item == "s3")
    }

    @Test("Any track of the album plays from the list, played ones too")
    func nowPlayingListRowsJump() throws {
        var queue = PlayQueue<String>()
        queue.play(["s1", "s2", "s3"], startingAt: 2)
        let played = try #require(NowPlayingList(queue).rows.first)
        queue.jump(to: played.id)
        let list = NowPlayingList(queue)
        #expect(queue.current?.item == "s1")
        #expect(list.rows.map(\.state) == [.current, .upcoming, .upcoming])
    }

    @Test("While a queued track plays, the album marks none current and keeps its order")
    func nowPlayingListDuringAQueuedTrack() {
        var queue = PlayQueue<String>()
        queue.play(["s1", "s2", "s3"])
        queue.addToQueue(["q1", "q2"])
        queue.advance()
        let list = NowPlayingList(queue)
        #expect(queue.current?.item == "q1")
        #expect(list.rows.map(\.state) == [.played, .upcoming, .upcoming])
        #expect(list.current == nil)
        #expect(list.rest.map(\.item) == ["s2", "s3"])
    }

    @Test("After the last track the whole album shows as played")
    func nowPlayingListAfterTheEnd() {
        var queue = PlayQueue<String>()
        queue.play(["s1", "s2"], startingAt: 1)
        #expect(NowPlayingList(queue).rest.isEmpty)
        queue.advance()
        let list = NowPlayingList(queue)
        #expect(list.rows.map(\.state) == [.played, .played])
        #expect(list.rest.isEmpty)
    }

    @Test("Rows number by the track's number on the album, else by their place in the source")
    func nowPlayingListNumbers() throws {
        var queue = PlayQueue<String>()
        queue.play(["s1", "s2", "s3"])
        let list = NowPlayingList(queue)
        let row = try #require(list.rest.first)
        #expect(row.position == 2)
        #expect(row.number(trackNumber: nil) == "02")
        #expect(row.number(trackNumber: 7) == "07")
    }

    @Test("The total row under the songs counts them and adds up their length")
    func nowPlayingListTotal() {
        let album = NowPlayingList.total(songs: 11, seconds: 49 * 60 + 12)
        #expect(album.count == "11 songs")
        #expect(album.length == "49 min")
        #expect(album.text == "11 songs · 49 min")
        #expect(NowPlayingList.total(songs: 1, seconds: 20).text == "1 song · 1 min")
        #expect(NowPlayingList.total(songs: 14, seconds: 72 * 60).length == "1 hr 12 min")
        let unknown = NowPlayingList.total(songs: 3, seconds: 0)
        #expect(unknown.length == nil)
        #expect(unknown.text == "3 songs")
    }

    // MARK: The playing album

    private let library = LoadedLibrary(
        title: "Music", serverName: nil,
        albums: [
            Album(id: "10", title: "Night Ferry", artistID: "a", artistName: "The Paper Lanterns"),
            Album(id: "11", title: "Night Ferry", artistID: "b", artistName: "Harbour Lights"),
            Album(id: "12", title: "Summer Mix", artistID: "v", artistName: "Various Artists"),
        ],
        isDemo: true)

    @Test("A track finds its album by key, else by title and artist, else by title")
    func playingAlbumLookup() {
        #expect(library.album(id: "11", title: "Night Ferry", artist: "The Paper Lanterns")?.id == "11")
        #expect(library.album(id: nil, title: "Night Ferry", artist: "Harbour Lights")?.id == "11")
        #expect(library.album(id: "99", title: "Summer Mix", artist: "Coral Static")?.id == "12")
        #expect(library.album(id: nil, title: "", artist: "Harbour Lights") == nil)
    }

    @Test("A track Plex lists carries its album's key and its number to the queue")
    func trackInfoCarriesAlbumAndNumber() throws {
        let json = #"{"ratingKey":"7","title":"Low Tide","index":3,"parentRatingKey":"10","parentTitle":"Night Ferry","Media":[]}"#
        let track = try JSONDecoder().decode(PlexTrack.self, from: Data(json.utf8))
        let info = TrackInfo(track)
        #expect(info.albumID == "10")
        #expect(info.trackNumber == 3)
    }

    @Test("Up Next learns a restored queue's titles from the album, asking once")
    func catalogLearnsAlbumOnce() async throws {
        let json = #"[{"ratingKey":"7","title":"Low Tide","index":1,"parentRatingKey":"10"},{"ratingKey":"8","title":"Pier Lights","index":2,"parentRatingKey":"10"}]"#
        let tracks = try JSONDecoder().decode([PlexTrack].self, from: Data(json.utf8))
        let library = FakePlexLibrary()
        library.change { $0.tracks["10"] = tracks }
        let catalog = TrackCatalog()

        let infos = await catalog.infos(for: ["8", "99"], learningAlbum: "10", from: library)
        #expect(infos["8"]?.title == "Pier Lights")
        #expect(infos["99"] == nil)
        _ = await catalog.infos(for: ["8", "99"], learningAlbum: "10", from: library)
        // The track no album named is asked for by key, once (#81).
        #expect(library.log == ["tracks 10", "tracks by key 99"])
    }

    @Test("Queued tracks from other albums get their titles after a relaunch, in one request")
    func catalogLooksUpOtherAlbumsByKey() async throws {
        let json = #"""
            [{"ratingKey":"7","title":"Low Tide","index":1,"parentRatingKey":"10"},
             {"ratingKey":"21","title":"Glass Harbour","index":4,"parentRatingKey":"20","parentTitle":"Coastline"},
             {"ratingKey":"31","title":"Paper Moon","index":2,"parentRatingKey":"30"}]
            """#
        let tracks = try JSONDecoder().decode([PlexTrack].self, from: Data(json.utf8))
        let library = FakePlexLibrary()
        library.change {
            $0.tracks["10"] = [tracks[0]]
            $0.tracks["20"] = [tracks[1]]
            $0.tracks["30"] = [tracks[2]]
        }
        let catalog = TrackCatalog()
        // The queue: two tracks queued from other albums, then the playing album.
        let infos = await catalog.infos(for: ["21", "31", "7"], learningAlbum: "10", from: library)
        #expect(infos["21"]?.title == "Glass Harbour")
        #expect(infos["21"]?.album == "Coastline")
        #expect(infos["31"]?.title == "Paper Moon")
        #expect(library.log == ["tracks 10", "tracks by key 21,31"])
    }

    @Test("A failed lookup by key is asked again next time")
    func catalogRetriesAfterFailure() async {
        let catalog = TrackCatalog()
        _ = await catalog.infos(for: ["21"], learningAlbum: nil, from: OfflinePlexLibrary())
        let library = FakePlexLibrary()
        _ = await catalog.infos(for: ["21"], learningAlbum: nil, from: library)
        #expect(library.log == ["tracks by key 21"])
    }

    @Test("Up Next asks nothing when the catalog knows every track")
    func catalogKnownAsksNothing() async {
        let library = FakePlexLibrary()
        let catalog = TrackCatalog()
        await catalog.remember([
            TrackInfo(ratingKey: "7", title: "Low Tide", artist: "The Paper Lanterns", album: "Night Ferry", duration: 180, part: nil),
        ])
        let infos = await catalog.infos(for: ["7"], learningAlbum: "10", from: library)
        #expect(infos["7"]?.title == "Low Tide")
        #expect(library.log.isEmpty)
    }

    // MARK: The inspector's pane

    @Test("With nothing loaded the inspector shows the album")
    func paneWithoutTrack() {
        let pane = MacInspectorPane()
        #expect(pane.shown(isLoaded: false) == .album)
        #expect(pane.shown(isLoaded: true) == .nowPlaying)
    }

    @Test("Playing something new shows Now Playing, even after the user chose the album")
    func panePlayingShowsNowPlaying() {
        var pane = MacInspectorPane()
        var queue = PlayQueue<String>()
        queue.play(["a1", "a2"])
        pane.queueChanged(queue)
        pane.choose(.album)
        #expect(pane.shown(isLoaded: true) == .album)
        queue.play(["b1", "b2"])
        pane.queueChanged(queue)
        #expect(pane.shown(isLoaded: true) == .nowPlaying)
    }

    @Test("The user's choice of the album holds while the same source plays on")
    func paneChoiceHolds() {
        var pane = MacInspectorPane()
        var queue = PlayQueue<String>()
        queue.play(["a1", "a2", "a3"])
        pane.queueChanged(queue)
        pane.choose(.album)
        queue.advance()
        queue.addToQueue(["q1"])
        pane.queueChanged(queue)
        #expect(pane.shown(isLoaded: true) == .album)
    }

    @Test("An emptied queue doesn't change the user's choice")
    func paneEmptiedQueue() {
        var pane = MacInspectorPane()
        var queue = PlayQueue<String>()
        queue.play(["a1"])
        pane.queueChanged(queue)
        pane.choose(.album)
        pane.queueChanged(PlayQueue())
        #expect(pane.chosen == .album)
    }
}
