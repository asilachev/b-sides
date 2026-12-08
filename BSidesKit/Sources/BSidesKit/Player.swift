import Foundation
import Observation
import os

/// Plays the queue (#9): asks the `TrackSource` for each track's stream, hands it to the
/// `AudioEngine` with the next track loaded ahead for gapless playback, and moves the
/// `PlayQueue` along as tracks end.
///
/// A main-actor `@Observable` class rather than an actor: SwiftUI reads its state on the main
/// actor without `await`, AVFoundation's and MediaPlayer's callbacks arrive on the main thread,
/// and the only slow work, fetching a track, is awaited without blocking it.
@MainActor
@Observable
public final class Player {
    public enum Status: Hashable, Sendable {
        /// Nothing loaded: before the first track and after the queue's end.
        case stopped
        /// Fetching the current track's stream.
        case loading
        case playing
        case paused
    }

    /// "Previous" restarts the track when playback is further in than this, in seconds, and
    /// goes back in the queue otherwise.
    public static let restartThreshold: Double = 3

    /// How far Volume Up and Volume Down move the volume (⌘↑ and ⌘↓ on the Mac, #70).
    public static let volumeStep: Double = 0.1

    /// What plays now and next (docs/design.md → The queue). Change it with `editQueue`.
    public private(set) var queue = PlayQueue<String>()
    /// The current track, once its stream is known.
    public private(set) var track: PlayableTrack?
    public private(set) var status = Status.stopped
    /// Seconds into the current track.
    public private(set) var elapsed: Double = 0
    /// The current track's length in seconds, from the library or else the stream.
    public private(set) var duration: Double?
    /// The last thing that went wrong, with the token redacted; cleared by the next track.
    public private(set) var error: PlaybackError?
    /// How loud the player plays, from 0 (silent) to 1 (full), apart from the system's output
    /// volume (#70). Change it with `setVolume(_:)`; the app keeps it between launches.
    public private(set) var volume: Double = 1
    /// Counts the tracks shown from the queue, so a track that plays again with repeat one,
    /// the same queue entry, reads as a new play for the reports (#77).
    public private(set) var trackStarts = 0

    @ObservationIgnored private let engine: any AudioEngine
    @ObservationIgnored private let source: any TrackSource
    @ObservationIgnored private let store: (any QueueStore)?
    @ObservationIgnored private let logSink: @Sendable (String) -> Void
    /// The entry the engine has queued after the current one, and its track.
    @ObservationIgnored private var preloaded: (entry: PlayQueue<String>.Entry, track: PlayableTrack)?
    /// Bumped whenever the current track changes, so a fetch that finishes late is dropped.
    @ObservationIgnored private var generation = 0
    /// Whether to start playing once the current track's stream arrives.
    @ObservationIgnored private var playWhenLoaded = false
    /// `elapsed` when the queue was last saved, so playback saves now and then, not every tick.
    @ObservationIgnored private var savedElapsed: Double = 0

    /// - Parameter log: where diagnostics go; the default is the unified log. Every message is
    ///   redacted first, so the token never reaches it.
    public init(
        engine: any AudioEngine,
        source: any TrackSource,
        store: (any QueueStore)? = nil,
        log: @escaping @Sendable (String) -> Void = Player.unifiedLog
    ) {
        self.engine = engine
        self.source = source
        self.store = store
        self.logSink = log
        engine.onEvent = { [weak self] event in
            Task { await self?.handle(event) }
        }
    }

    public nonisolated static let unifiedLog: @Sendable (String) -> Void = { message in
        Logger(subsystem: "com.silachev.bsides", category: "playback")
            .error("\(message, privacy: .public)")
    }

    // MARK: Starting

    /// Plays `items`, such as an album's tracks, from `index`. Up next is kept (#10).
    public func play(_ items: [String], startingAt index: Int = 0) async {
        queue.play(items, startingAt: index)
        save()
        await startCurrent(at: 0, playing: true)
    }

    /// Loads the queue saved at the last launch, paused where it was, so the lock screen and
    /// the mini player show it and play resumes from there.
    public func restore() async {
        guard let store else { return }
        do {
            guard let saved = try store.load() else { return }
            queue = saved
            savedElapsed = saved.elapsed
            await startCurrent(at: saved.elapsed, playing: false)
        } catch {
            log("Couldn't load the saved queue: \(error)")
        }
    }

    // MARK: Controls

    public func resume() async {
        switch status {
        case .paused:
            engine.play()
            status = .playing
        case .loading:
            playWhenLoaded = true
        case .stopped:
            // After an error the current entry is still there to try again.
            if queue.current != nil { await startCurrent(at: queue.elapsed, playing: true) }
        case .playing:
            break
        }
    }

    public func pause() {
        switch status {
        case .playing:
            engine.pause()
            status = .paused
            save()
        case .loading:
            playWhenLoaded = false
        case .paused, .stopped:
            break
        }
    }

    public func togglePlayPause() async {
        if status == .playing || (status == .loading && playWhenLoaded) {
            pause()
        } else {
            await resume()
        }
    }

    /// Skips to the next entry: up next first, then the source. At the end, playback stops.
    public func next() async {
        let playing = isPlayingOrAboutTo
        if queue.advance() == nil {
            stop()
        } else {
            save()
            await startCurrent(at: 0, playing: playing)
        }
    }

    /// Restarts the track when it's more than `restartThreshold` seconds in; else goes back in
    /// the queue, or restarts the first track of the source.
    public func previous() async {
        let playing = isPlayingOrAboutTo
        let before = queue.current?.id
        if track != nil, elapsed > Self.restartThreshold {
            seek(to: 0)
            return
        }
        // After the end of the queue, this goes back to the source's last track.
        guard let now = queue.goBack() else { return }
        if now.id == before {
            seek(to: 0)
        } else {
            save()
            await startCurrent(at: 0, playing: playing)
        }
    }

    public func seek(to seconds: Double) {
        guard track != nil else { return }
        let target = max(0, duration.map { min(seconds, $0) } ?? seconds)
        engine.seek(to: target)
        elapsed = target
        queue.elapsed = target
        save()
    }

    /// Sets the volume, kept between 0 and 1. A value that isn't a number changes nothing.
    public func setVolume(_ value: Double) {
        guard !value.isNaN else { return }
        volume = min(max(value, 0), 1)
        engine.setVolume(Float(volume))
    }

    /// Turns the volume up to the next whole step, so steps land on 0.1, 0.2… even after the
    /// slider left it between them.
    public func volumeUp() {
        let steps = (volume * Self.stepsPerFullVolume + 1e-9).rounded(.down)
        setVolume((steps + 1) / Self.stepsPerFullVolume)
    }

    /// Turns the volume down to the step below.
    public func volumeDown() {
        let steps = (volume * Self.stepsPerFullVolume - 1e-9).rounded(.up)
        setVolume((steps - 1) / Self.stepsPerFullVolume)
    }

    /// Steps counted as whole numbers and divided at the end, so three steps up is exactly 0.3.
    private static var stepsPerFullVolume: Double { (1 / volumeStep).rounded() }

    // MARK: Shuffle and repeat (#77)

    /// Shuffles the rest of the source, or puts it back in order (`PlayQueue.setShuffle`); the
    /// track after the current one is loaded ahead again.
    public func setShuffle(_ on: Bool) async {
        await editQueue { $0.setShuffle(on) }
    }

    public func toggleShuffle() async {
        await setShuffle(!queue.isShuffled)
    }

    /// Sets what happens at a track's end; the next track loaded ahead follows it, so repeat one
    /// loads the current track again and repeat all the source's first after its last.
    public func setRepeatMode(_ mode: PlayQueue<String>.RepeatMode) async {
        await editQueue { $0.repeatMode = mode }
    }

    /// The repeat button: off, all, one, then off again.
    public func cycleRepeatMode() async {
        await setRepeatMode(queue.repeatMode.next)
    }

    /// Changes the queue, such as "Play next" or a reorder, and keeps the engine in step: a new
    /// current entry starts, a new next entry is loaded ahead.
    public func editQueue(_ edit: (inout PlayQueue<String>) -> Void) async {
        let before = queue.current?.id
        let playing = isPlayingOrAboutTo
        edit(&queue)
        save()
        if queue.current?.id != before {
            if queue.current == nil { stop() } else { await startCurrent(at: 0, playing: playing) }
        } else {
            await preloadNext()
        }
    }

    /// Saves the queue and the position now, such as when the app goes to the background.
    public func save() {
        guard let store else { return }
        queue.elapsed = elapsed
        savedElapsed = elapsed
        do {
            try store.save(queue)
        } catch {
            log("Couldn't save the queue: \(error)")
        }
    }

    // MARK: The engine

    /// What the engine reported. `internal` so tests can await each event.
    func handle(_ event: AudioEngineEvent) async {
        switch event {
        case .progress(let seconds, let streamDuration):
            guard status == .playing || status == .paused else { return }
            elapsed = seconds
            queue.elapsed = seconds
            if track?.duration == nil, let streamDuration { duration = streamDuration }
            if abs(seconds - savedElapsed) >= 10 { save() }

        case .advanced(let id):
            guard let preloaded, preloaded.entry.id == id else {
                // The engine moved to something we no longer expect: start over from the queue.
                if queue.advanceAfterEnd() == nil { stop() } else { await startCurrent(at: 0, playing: true) }
                return
            }
            queue.advanceAfterEnd()
            self.preloaded = nil
            generation += 1
            show(preloaded.track)
            save()
            await preloadNext()

        case .ended:
            if queue.advanceAfterEnd() == nil {
                stop()
            } else {
                // The next track wasn't loaded ahead in time: start it now, with a gap.
                save()
                await startCurrent(at: 0, playing: true)
            }

        case .failed(let id, let message):
            let failure = PlaybackError.engine(PlexToken.redacting(message))
            log("Playback failed: \(failure)")
            if id == queue.current?.id {
                error = failure
                status = .stopped
                engine.stop()
                preloaded = nil
            } else if id == preloaded?.entry.id {
                // Try it again when it comes up; the error shows then if it fails for good.
                preloaded = nil
                engine.setNext(nil)
            }

        case .playingChanged(let playing):
            if status == .playing, !playing {
                status = .paused
                save()
            } else if status == .paused, playing {
                status = .playing
            }
        }
    }

    // MARK: Loading

    private var isPlayingOrAboutTo: Bool {
        status == .playing || (status == .loading && playWhenLoaded)
    }

    /// Fetches the current entry's track and loads it into the engine, `seconds` in.
    private func startCurrent(at seconds: Double, playing: Bool) async {
        generation += 1
        let generation = generation
        guard let entry = queue.current else { return stop() }
        preloaded = nil
        playWhenLoaded = playing
        status = .loading
        elapsed = seconds
        error = nil
        let fetched: PlayableTrack
        do {
            fetched = try await source.track(for: entry.item)
        } catch {
            guard generation == self.generation else { return }
            let failure = PlaybackError.trackUnavailable(PlexToken.redacting("\(error)"))
            log("Couldn't load a track: \(failure)")
            self.error = failure
            status = .stopped
            engine.stop()
            return
        }
        guard generation == self.generation else { return }
        show(fetched)
        elapsed = seconds
        engine.load(AudioEngineItem(id: entry.id, url: fetched.streamURL, headers: fetched.streamHeaders), startingAt: seconds, next: nil)
        if playWhenLoaded {
            engine.play()
            status = .playing
        } else {
            status = .paused
        }
        await preloadNext()
    }

    /// Loads the entry after the current one into the engine, so it follows with no gap.
    private func preloadNext() async {
        let generation = generation
        var peek = queue
        guard queue.current != nil, let entry = peek.advanceAfterEnd() else {
            if preloaded != nil {
                preloaded = nil
                engine.setNext(nil)
            }
            return
        }
        guard preloaded?.entry.id != entry.id else { return }
        do {
            let next = try await source.track(for: entry.item)
            // Drop it if the current track or the queue changed while it loaded.
            var again = queue
            guard generation == self.generation, again.advanceAfterEnd()?.id == entry.id else { return }
            preloaded = (entry, next)
            engine.setNext(AudioEngineItem(id: entry.id, url: next.streamURL, headers: next.streamHeaders))
        } catch {
            // Not fatal yet: the track gets another try when it comes up.
            log("Couldn't load the next track: \(PlexToken.redacting("\(error)"))")
        }
    }

    private func show(_ track: PlayableTrack) {
        trackStarts += 1
        self.track = track
        duration = track.duration
        elapsed = 0
        error = nil
    }

    private func stop() {
        generation += 1
        engine.stop()
        preloaded = nil
        track = nil
        duration = nil
        elapsed = 0
        status = .stopped
        save()
    }

    private func log(_ message: String) {
        logSink(PlexToken.redacting(message))
    }
}

/// Why playback stopped. The text is redacted: it never holds the Plex token.
public enum PlaybackError: Error, Hashable, Sendable, CustomStringConvertible {
    /// The source couldn't give a stream for the track, such as when the server is unreachable.
    case trackUnavailable(String)
    /// The engine couldn't play the stream.
    case engine(String)

    public var description: String {
        switch self {
        case .trackUnavailable(let reason): "The track isn't available: \(reason)"
        case .engine(let reason): "The track couldn't play: \(reason)"
        }
    }
}
