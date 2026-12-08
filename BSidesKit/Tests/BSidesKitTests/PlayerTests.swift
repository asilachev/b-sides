import Foundation
import Synchronization
import Testing

@testable import BSidesKit

/// docs/plan.md → #9: the player drives the queue through the engine, loading each next track
/// ahead so albums play gapless. A fake engine and source stand in for AVFoundation and Plex.
@MainActor
@Suite("Player")
struct PlayerTests {
    nonisolated static let token = "demo-token-5f2c"

    // MARK: Fakes

    /// Records what the player asks for; tests send its events through `player.handle`.
    final class FakeEngine: AudioEngine {
        var onEvent: ((AudioEngineEvent) -> Void)?
        private(set) var current: AudioEngineItem?
        private(set) var next: AudioEngineItem?
        private(set) var startedAt: Double?
        private(set) var isPlaying = false
        private(set) var seeks: [Double] = []
        private(set) var stops = 0
        private(set) var volume: Float = 1

        func load(_ item: AudioEngineItem, startingAt seconds: Double, next: AudioEngineItem?) {
            current = item
            self.next = next
            startedAt = seconds
        }

        func setNext(_ item: AudioEngineItem?) { next = item }
        func play() { isPlaying = true }
        func pause() { isPlaying = false }
        func seek(to seconds: Double) { seeks.append(seconds) }
        func setVolume(_ volume: Float) { self.volume = volume }

        func stop() {
            current = nil
            next = nil
            isPlaying = false
            stops += 1
        }

        /// What the real engine does when the current item ends: the next one takes over.
        func finishCurrent() -> AudioEngineEvent {
            guard let next else {
                current = nil
                return .ended
            }
            current = next
            self.next = nil
            return .advanced(to: next.id)
        }
    }

    /// Made-up tracks on a made-up server, with the token in a header as Plex takes it (#187).
    struct FakeSource: TrackSource {
        var failing: Set<String> = []

        func track(for item: String) async throws -> PlayableTrack {
            let url = URL(string: "https://192-0-2-1.demo.plex.direct:32400/library/parts/\(item)/file.flac")!
            if failing.contains(item) {
                // A URL from elsewhere could carry the token in its query, and an error show it.
                let failing = URL(string: url.absoluteString + "?X-Plex-Token=\(PlayerTests.token)")!
                throw URLError(.cannotConnectToHost, userInfo: [NSURLErrorFailingURLErrorKey: failing])
            }
            return PlayableTrack(
                item: item, title: "Track \(item)", artist: "The Paper Lanterns",
                album: "Night Ferry", duration: 200, streamURL: url,
                streamHeaders: StreamHeaders(token: PlexToken(PlayerTests.token))
            )
        }
    }

    final class MemoryStore: QueueStore {
        let saved = Mutex<PlayQueue<String>?>(nil)
        func load() throws -> PlayQueue<String>? { saved.withLock { $0 } }
        func save(_ queue: PlayQueue<String>) throws { saved.withLock { $0 = queue } }
    }

    final class LogRecorder: Sendable {
        let lines = Mutex<[String]>([])
        var sink: @Sendable (String) -> Void { { line in self.lines.withLock { $0.append(line) } } }
    }

    let engine = FakeEngine()
    let store = MemoryStore()

    private func makePlayer(
        source: FakeSource = FakeSource(), log: LogRecorder = LogRecorder()
    ) -> Player {
        Player(engine: engine, source: source, store: store, log: log.sink)
    }

    /// An album of four made-up tracks, playing from `index`.
    private func playAlbum(_ player: Player, startingAt index: Int = 0) async {
        await player.play(["a1", "a2", "a3", "a4"], startingAt: index)
    }

    /// The queue item the engine's current or next stream is for.
    private func item(_ engineItem: AudioEngineItem?, in player: Player) -> String? {
        guard let id = engineItem?.id else { return nil }
        let queue = player.queue
        return (queue.source + queue.upNext + [queue.current].compactMap(\.self))
            .first { $0.id == id }?.item
    }

    // MARK: Playing through

    @Test("Playing an album starts its track and loads the next one ahead for gapless playback")
    func playLoadsNextAhead() async {
        let player = makePlayer()
        await playAlbum(player, startingAt: 1)
        #expect(player.status == .playing)
        #expect(player.track?.item == "a2")
        #expect(item(engine.current, in: player) == "a2")
        #expect(item(engine.next, in: player) == "a3")
        #expect(engine.isPlaying)
    }

    @Test("When a track ends, the queue advances and the one after is loaded ahead")
    func advancingThroughTheQueue() async {
        let player = makePlayer()
        await playAlbum(player)
        await player.handle(engine.finishCurrent())
        #expect(player.track?.item == "a2")
        #expect(player.queue.current?.item == "a2")
        #expect(item(engine.current, in: player) == "a2")
        #expect(item(engine.next, in: player) == "a3")
        #expect(player.elapsed == 0)
    }

    @Test("Up next plays before the rest of the source")
    func upNextBeforeSource() async {
        let player = makePlayer()
        await playAlbum(player)
        await player.editQueue { $0.addToQueue(["q1"]) }
        #expect(item(engine.next, in: player) == "q1")

        await player.handle(engine.finishCurrent())
        #expect(player.track?.item == "q1")
        #expect(item(engine.next, in: player) == "a2")

        await player.handle(engine.finishCurrent())
        #expect(player.track?.item == "a2")
    }

    @Test("Next skips to the next entry and keeps playing")
    func nextSkips() async {
        let player = makePlayer()
        await playAlbum(player)
        await player.next()
        #expect(player.track?.item == "a2")
        #expect(item(engine.current, in: player) == "a2")
        #expect(engine.isPlaying)
    }

    @Test("A track that ends before the next one loaded still moves on")
    func endedWithoutPreloadStartsNext() async {
        let player = makePlayer()
        await playAlbum(player)
        engine.setNext(nil)
        await player.handle(.ended)
        #expect(player.track?.item == "a2")
        #expect(player.status == .playing)
    }

    // MARK: Previous

    @Test("Previous restarts the track when more than 3 seconds in")
    func previousRestarts() async {
        let player = makePlayer()
        await playAlbum(player, startingAt: 2)
        await player.handle(.progress(elapsed: 42, duration: 200))
        await player.previous()
        #expect(player.track?.item == "a3")
        #expect(engine.seeks == [0])
        #expect(player.elapsed == 0)
    }

    @Test("Previous goes back a track within the first 3 seconds")
    func previousGoesBack() async {
        let player = makePlayer()
        await playAlbum(player, startingAt: 2)
        await player.handle(.progress(elapsed: 2, duration: 200))
        await player.previous()
        #expect(player.track?.item == "a2")
        #expect(item(engine.current, in: player) == "a2")
        #expect(item(engine.next, in: player) == "a3")
    }

    @Test("Previous on the album's first track restarts it")
    func previousAtStartRestarts() async {
        let player = makePlayer()
        await playAlbum(player)
        await player.previous()
        #expect(player.track?.item == "a1")
        #expect(engine.seeks == [0])
    }

    @Test("Previous after the end of the queue goes back to the last track")
    func previousAfterEnd() async {
        let player = makePlayer()
        await playAlbum(player, startingAt: 3)
        await player.handle(engine.finishCurrent())
        await player.previous()
        #expect(player.track?.item == "a4")
        #expect(item(engine.current, in: player) == "a4")
    }

    // MARK: The end

    @Test("The end of the queue stops playback")
    func endOfQueueStops() async {
        let player = makePlayer()
        await playAlbum(player, startingAt: 3)
        #expect(engine.next == nil)
        await player.handle(engine.finishCurrent())
        #expect(player.status == .stopped)
        #expect(player.track == nil)
        #expect(player.queue.current == nil)
        #expect(engine.current == nil)
    }

    @Test("Next on the last track stops playback")
    func nextAtEndStops() async {
        let player = makePlayer()
        await playAlbum(player, startingAt: 3)
        await player.next()
        #expect(player.status == .stopped)
        #expect(engine.stops > 0)
    }

    // MARK: Controls and the engine

    @Test("Pause and resume reach the engine")
    func pauseAndResume() async {
        let player = makePlayer()
        await playAlbum(player)
        player.pause()
        #expect(player.status == .paused)
        #expect(!engine.isPlaying)
        await player.togglePlayPause()
        #expect(player.status == .playing)
        #expect(engine.isPlaying)
    }

    @Test("When the engine pauses on its own, such as for a call, the player shows paused")
    func enginePauseShows() async {
        let player = makePlayer()
        await playAlbum(player)
        await player.handle(.playingChanged(false))
        #expect(player.status == .paused)
    }

    @Test("Seeking moves the engine and the elapsed time, within the track")
    func seekMoves() async {
        let player = makePlayer()
        await playAlbum(player)
        player.seek(to: 500)
        #expect(engine.seeks == [200])
        #expect(player.elapsed == 200)
    }

    @Test("Seeking before anything is loaded does nothing")
    func seekWithoutTrack() {
        let player = makePlayer()
        player.seek(to: 30)
        #expect(engine.seeks.isEmpty)
        #expect(player.elapsed == 0)
    }

    @Test("Seeking below zero lands at the start of the track")
    func seekClampsAtStart() async {
        let player = makePlayer()
        await playAlbum(player)
        player.seek(to: -5)
        #expect(engine.seeks == [0])
    }

    // MARK: Volume (#70)

    @Test("The volume starts full and reaches the engine when set")
    func volumeReachesEngine() {
        let player = makePlayer()
        #expect(player.volume == 1)
        player.setVolume(0.4)
        #expect(player.volume == 0.4)
        #expect(engine.volume == 0.4)
    }

    @Test("The volume stays between silent and full")
    func volumeClamps() {
        let player = makePlayer()
        player.setVolume(1.7)
        #expect(player.volume == 1)
        player.setVolume(-0.2)
        #expect(player.volume == 0)
        #expect(engine.volume == 0)
        player.setVolume(.nan)
        #expect(player.volume == 0)
    }

    @Test("Volume up and down move a whole step and stop at the ends")
    func volumeSteps() {
        let player = makePlayer()
        player.volumeUp()
        #expect(player.volume == 1)
        player.volumeDown()
        player.volumeDown()
        player.volumeDown()
        #expect(player.volume == 0.7)
        for _ in 0..<12 { player.volumeDown() }
        #expect(player.volume == 0)
        player.volumeUp()
        player.volumeUp()
        player.volumeUp()
        #expect(player.volume == 0.3)
    }

    @Test("Volume steps from a slider's in-between value land on the next whole step")
    func volumeStepsSnap() {
        let player = makePlayer()
        player.setVolume(0.47)
        player.volumeUp()
        #expect(player.volume == 0.5)
        player.setVolume(0.47)
        player.volumeDown()
        #expect(player.volume == 0.4)
    }

    @Test("The volume holds across tracks")
    func volumeHoldsAcrossTracks() async {
        let player = makePlayer()
        player.setVolume(0.3)
        await playAlbum(player)
        await player.next()
        #expect(player.volume == 0.3)
        #expect(engine.volume == 0.3)
    }

    // MARK: The token

    @Test("The token goes in the headers the engine sends, not in the stream URL")
    func tokenInStreamHeaders() async throws {
        let player = makePlayer()
        await playAlbum(player)
        let current = try #require(engine.current)
        #expect(!current.url.absoluteString.contains(Self.token))
        #expect(current.headers.fields["X-Plex-Token"] == Self.token)
        #expect(!"\(current)".contains(Self.token))
        let next = try #require(engine.next)
        #expect(next.headers.fields["X-Plex-Token"] == Self.token)
    }

    @Test("A failing stream never puts the token in the error or the log")
    func tokenNotInEngineErrors() async throws {
        let log = LogRecorder()
        let player = makePlayer(log: log)
        await playAlbum(player)
        let url = try #require(engine.current?.url)
        let id = try #require(engine.current?.id)
        // As a URL with the token in its query would show it: the redaction still holds.
        await player.handle(.failed(id, message: "Cannot open \(url.absoluteString)?X-Plex-Token=\(Self.token)"))
        let error = try #require(player.error)
        #expect(player.status == .stopped)
        #expect(!error.description.contains(Self.token))
        #expect(error.description.contains("X-Plex-Token=<redacted>"))
        #expect(!log.lines.withLock { $0 }.isEmpty)
        #expect(log.lines.withLock { $0 }.allSatisfy { !$0.contains(Self.token) })
    }

    @Test("A track the source can't load never puts the token in the error or the log")
    func tokenNotInSourceErrors() async throws {
        let log = LogRecorder()
        let player = makePlayer(source: FakeSource(failing: ["a1", "a2"]), log: log)
        await playAlbum(player)
        let error = try #require(player.error)
        #expect(player.status == .stopped)
        #expect(!error.description.contains(Self.token))
        #expect(!log.lines.withLock { $0 }.isEmpty)
        #expect(log.lines.withLock { $0 }.allSatisfy { !$0.contains(Self.token) })
    }

    // MARK: Saving

    @Test("The queue and the position survive a relaunch, paused where they were")
    func queuePersists() async throws {
        let first = makePlayer()
        await playAlbum(first, startingAt: 1)
        await first.editQueue { $0.addToQueue(["q1"]) }
        await first.handle(.progress(elapsed: 64, duration: 200))
        first.pause()

        let relaunched = Player(engine: FakeEngine(), source: FakeSource(), store: store)
        await relaunched.restore()
        #expect(relaunched.queue == first.queue)
        #expect(relaunched.track?.item == "a2")
        #expect(relaunched.elapsed == 64)
        #expect(relaunched.status == .paused)
    }

    @Test("A restored queue loads the engine at the saved position")
    func restoreLoadsEngineAtPosition() async {
        var saved = PlayQueue<String>()
        saved.play(["a1", "a2"])
        saved.elapsed = 30
        try? store.save(saved)
        let player = makePlayer()
        await player.restore()
        #expect(engine.startedAt == 30)
        #expect(!engine.isPlaying)
        await player.resume()
        #expect(engine.isPlaying)
    }

    @Test("Playing saves the queue as it moves on")
    func playingSaves() async throws {
        let player = makePlayer()
        await playAlbum(player)
        await player.handle(engine.finishCurrent())
        let saved = try #require(try store.load())
        #expect(saved.current?.item == "a2")
    }

    // MARK: Shuffle and repeat (#77)

    @Test("Repeat one loads the current track again ahead, and plays it again gapless")
    func repeatOneReplaysGapless() async {
        let player = makePlayer()
        await playAlbum(player, startingAt: 1)
        await player.setRepeatMode(.one)
        #expect(item(engine.next, in: player) == "a2")
        let starts = player.trackStarts
        await player.handle(engine.finishCurrent())
        #expect(player.track?.item == "a2")
        #expect(player.queue.current?.item == "a2")
        #expect(player.trackStarts == starts + 1)
        #expect(item(engine.next, in: player) == "a2")
        // Next still moves on.
        await player.next()
        #expect(player.track?.item == "a3")
    }

    @Test("Repeat all loads the source's first track ahead at its last")
    func repeatAllLoadsTheFirstAhead() async {
        let player = makePlayer()
        await playAlbum(player, startingAt: 3)
        #expect(engine.next == nil)
        await player.setRepeatMode(.all)
        #expect(item(engine.next, in: player) == "a1")
        await player.handle(engine.finishCurrent())
        #expect(player.track?.item == "a1")
        await player.setRepeatMode(.off)
        #expect(item(engine.next, in: player) == "a2")
    }

    @Test("Shuffle keeps the current track playing and loads the new next one ahead")
    func shuffleKeepsPlaying() async throws {
        let player = makePlayer()
        await playAlbum(player)
        await player.setShuffle(true)
        #expect(player.queue.isShuffled)
        #expect(player.track?.item == "a1")
        #expect(engine.isPlaying)
        #expect(item(engine.next, in: player) == player.queue.rest.first?.item)
        let saved = try #require(try store.load())
        #expect(saved.isShuffled)
        await player.cycleRepeatMode()
        #expect(player.queue.repeatMode == .all)
    }
}

@Suite("Queue file")
struct FileQueueStoreTests {
    @Test("The queue file round-trips the queue")
    func roundTrip() throws {
        let folder = FileManager.default.temporaryDirectory
            .appending(path: "bsides-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = FileQueueStore(url: folder.appending(path: "queue.json"))
        #expect(try store.load() == nil)

        var queue = PlayQueue<String>()
        queue.play(["a1", "a2", "a3"], startingAt: 1)
        queue.addToQueue(["q1"])
        queue.elapsed = 12.5
        try store.save(queue)
        #expect(try store.load() == queue)
    }

    @Test("An unreadable queue file is kept aside, not overwritten")
    func unreadableKept() throws {
        let folder = FileManager.default.temporaryDirectory
            .appending(path: "bsides-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "queue.json")
        try Data("not a queue".utf8).write(to: url)
        #expect(throws: (any Error).self) { try FileQueueStore(url: url).load() }
        let kept = try FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))
        #expect(kept.contains { $0.hasPrefix("queue-unreadable-") })
    }
}
