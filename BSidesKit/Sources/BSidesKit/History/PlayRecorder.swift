import Foundation
import Observation

/// What the recorder tells its listeners: a track started, or a play ended and was recorded.
public enum PlayEvent: Hashable, Sendable {
    /// A track began to play; Last.fm's "now playing" follows it (#129).
    case started(NowListening)
    /// A track left, by ending or a skip, having been heard for long enough to keep.
    case recorded(PlayRecord)
}

/// The track that just began to play.
public struct NowListening: Hashable, Sendable {
    public var trackKey: String
    public var title: String
    public var artist: String
    public var album: String
    public var albumKey: String?
    public var duration: Double?
    public var library: String
    public var startedAt: Date

    public init(
        trackKey: String, title: String, artist: String, album: String, albumKey: String?,
        duration: Double?, library: String, startedAt: Date
    ) {
        self.trackKey = trackKey
        self.title = title
        self.artist = artist
        self.album = album
        self.albumKey = albumKey
        self.duration = duration
        self.library = library
        self.startedAt = startedAt
    }
}

/// Follows `Player` and turns what it plays into `PlayRecord`s (#130), the way `PlexReporter`
/// follows it, so the playback rules stay in `Player`.
///
/// - **Listened:** only progress while playing counts; a seek (a jump the clock can't explain),
///   a pause and loading add nothing.
/// - **Finished or skipped:** a track that left having reached `finishedFraction` of its length
///   finished, as Plex's "played" does (`PlexReporter.playedFraction`); anything earlier is a skip.
/// - **Kept:** a play heard for at least `minimumListened` seconds, or finished. Rapid skips
///   through a queue leave nothing behind.
@MainActor
public final class PlayRecorder {
    public static let finishedFraction = PlexReporter.playedFraction
    public static let minimumListened: Double = 5
    /// Progress beyond the clock's time by more than this, in seconds, is a seek.
    static let seekTolerance: Double = 1.5

    /// What the recorder reads from the player.
    struct Snapshot: Hashable {
        var entry: UUID?
        var item: String?
        var track: PlayableTrack?
        var status: Player.Status
        var elapsed: Double
        var duration: Double?
    }

    private struct Current {
        let entry: UUID
        let now: NowListening
        var status: Player.Status
        var elapsed: Double
        var duration: Double?
        var listened: Double = 0
    }

    private let now: @Sendable () -> Date
    /// The open library's key, `demo` or `server:<machine id>`.
    private let library: @MainActor () -> String?
    /// The genre of an album, by rating key, from the library on the shelf.
    private let genre: @MainActor (_ albumKey: String?) -> String?
    private var listeners: [@MainActor (PlayEvent) -> Void] = []
    private var watching: Task<Void, Never>?
    private var current: Current?
    private var lastSnapshotAt: Date?

    /// Watches `player`.
    public convenience init(
        player: Player,
        library: @escaping @MainActor () -> String?,
        genre: @escaping @MainActor (_ albumKey: String?) -> String? = { _ in nil },
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        self.init(library: library, genre: genre, now: now)
        watching = Task { [weak self] in
            let snapshots = Observations { @MainActor [player] in
                Snapshot(
                    entry: player.queue.current?.id, item: player.queue.current?.item,
                    track: player.track, status: player.status, elapsed: player.elapsed,
                    duration: player.duration)
            }
            for await snapshot in snapshots {
                self?.observe(snapshot)
            }
        }
    }

    /// Without a player, so tests drive `observe` themselves.
    init(
        library: @escaping @MainActor () -> String?,
        genre: @escaping @MainActor (_ albumKey: String?) -> String?,
        now: @escaping @Sendable () -> Date
    ) {
        self.library = library
        self.genre = genre
        self.now = now
    }

    isolated deinit {
        watching?.cancel()
    }

    /// Calls `listener` with every event from now on.
    public func listen(_ listener: @escaping @MainActor (PlayEvent) -> Void) {
        listeners.append(listener)
    }

    /// Records the play in progress as it stands, such as when the app quits. It isn't recorded
    /// again: what plays on after this starts a new play.
    public func finishCurrent() {
        guard let current else { return }
        self.current = nil
        record(current)
    }

    /// Follows one change of the player. `internal` so tests can drive it.
    func observe(_ snapshot: Snapshot) {
        let time = now()
        let sinceLast = lastSnapshotAt.map { time.timeIntervalSince($0) } ?? 0
        lastSnapshotAt = time

        if var play = current {
            if snapshot.entry != play.entry || snapshot.status == .stopped {
                current = nil
                record(play)
            } else {
                if let duration = snapshot.duration { play.duration = duration }
                if play.status == .playing, snapshot.status == .playing || snapshot.status == .paused {
                    let step = snapshot.elapsed - play.elapsed
                    if step > 0, step <= sinceLast + Self.seekTolerance { play.listened += step }
                }
                if snapshot.status != .loading {
                    play.elapsed = snapshot.elapsed
                    play.status = snapshot.status
                }
                current = play
                return
            }
        }

        // A new play starts once the current entry's own track plays.
        guard snapshot.status == .playing, let entry = snapshot.entry, let track = snapshot.track,
            track.item == snapshot.item, let library = library()
        else { return }
        let listening = NowListening(
            trackKey: track.item, title: track.title, artist: track.artist, album: track.album,
            albumKey: track.albumID, duration: snapshot.duration ?? track.duration, library: library,
            startedAt: time)
        current = Current(
            entry: entry, now: listening, status: .playing, elapsed: snapshot.elapsed,
            duration: listening.duration)
        emit(.started(listening))
    }

    private func record(_ play: Current) {
        let finished = play.duration.map { $0 > 0 && play.elapsed >= $0 * Self.finishedFraction } ?? false
        guard finished || play.listened >= Self.minimumListened else { return }
        let record = PlayRecord(
            trackKey: play.now.trackKey, title: play.now.title, artist: play.now.artist,
            album: play.now.album, albumKey: play.now.albumKey, genre: genre(play.now.albumKey),
            library: play.now.library, startedAt: play.now.startedAt,
            listened: (play.listened * 10).rounded() / 10, duration: play.duration, finished: finished)
        emit(.recorded(record))
    }

    private func emit(_ event: PlayEvent) {
        for listener in listeners { listener(event) }
    }
}
