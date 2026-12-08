import Foundation

/// The scrubber's times under Now Playing (frame `Mac · Shelf` → Inspector Scrubber, #70):
/// elapsed on the left, what remains on the right with a minus sign, and where a drag or a
/// click lands.
public struct PlaybackTimes: Hashable, Sendable {
    public var elapsed: Double
    /// `nil` until the library or the stream knows the track's length.
    public var duration: Double?

    public init(elapsed: Double, duration: Double?) {
        self.elapsed = elapsed
        self.duration = duration
    }

    /// How far through the track playback is, from 0 to 1; 0 while the length is unknown.
    public var fraction: Double {
        guard let duration, duration > 0, elapsed.isFinite else { return 0 }
        return min(max(elapsed / duration, 0), 1)
    }

    /// "1:35".
    public var elapsedText: String {
        Self.format(elapsed)
    }

    /// "−2:36", with a true minus sign as the frame draws it; `nil` while the length is unknown.
    /// Counted in whole seconds from the elapsed text, so the two add up to the track's length.
    public var remainingText: String? {
        guard let duration, duration.isFinite else { return nil }
        let left = max(duration.rounded(.down) - max(elapsed, 0).rounded(.down), 0)
        return "\u{2212}" + Self.format(left)
    }

    /// The second a scrubber at `fraction` stands for, kept inside the track; `nil` while the
    /// length is unknown, since there's nothing to seek against.
    public func seconds(atFraction fraction: Double) -> Double? {
        guard let duration, duration > 0, !fraction.isNaN else { return nil }
        return min(max(fraction, 0), 1) * duration
    }

    /// How far the arrow keys and VoiceOver's swipes move the seekprint, in seconds (#79).
    public static let step: Double = 10

    /// The second `step` seconds on (or back, for a negative count) from `elapsed`, kept inside
    /// the track; `nil` while the length is unknown.
    public func seconds(steppedBy steps: Int) -> Double? {
        guard let duration, duration > 0 else { return nil }
        return min(max(elapsed + Double(steps) * Self.step, 0), duration)
    }

    /// The same times with the scrubber dragged to `fraction`, for the labels while it moves.
    public func scrubbed(to fraction: Double) -> PlaybackTimes {
        PlaybackTimes(elapsed: seconds(atFraction: fraction) ?? elapsed, duration: duration)
    }

    /// "m:ss", or "h:mm:ss" from an hour on.
    public static func format(_ seconds: Double) -> String {
        let total = seconds.isFinite ? Int(max(seconds, 0).rounded(.down)) : 0
        let hours = total / 3600
        let minutes = total / 60 % 60
        let rest = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, rest)
            : String(format: "%d:%02d", minutes, rest)
    }
}

/// The songs the Mac's Now Playing lists (frame `Mac · Shelf` → Inspector Queue, #70, #98, #193):
/// the whole album or list the music comes from, every track in its order, with the ones already
/// played, the current one and the ones to come told apart. The owner didn't like the played
/// tracks disappearing: "Shall display full album" (#98). What the user queued isn't listed: "no
/// queue, just songs of current album" (#193). The queue's up next still plays as before
/// (`PlayQueue`); only its display went.
public struct NowPlayingList: Hashable, Sendable {
    public struct Row: Identifiable, Hashable, Sendable {
        /// Where a row stands against the current track.
        public enum State: Hashable, Sendable {
            /// Already played, or skipped past: shown dimmed.
            case played
            /// Playing now, or paused there: marked.
            case current
            /// Still to play.
            case upcoming
        }

        /// The queue entry, which a click jumps to.
        public let id: UUID
        /// The track's rating key.
        public let item: String
        /// Where the entry sits in the source, from 1.
        public let position: Int
        public let state: State

        public init(id: UUID, item: String, position: Int, state: State = .upcoming) {
            self.id = id
            self.item = item
            self.position = position
            self.state = state
        }

        /// The number the row shows, "03": the track's number on its album when the library
        /// knows it, else its place in the source.
        public func number(trackNumber: Int?) -> String {
            String(format: "%02d", trackNumber ?? position)
        }
    }

    /// Every entry of the source, in its order (#98). While a queued track plays, the source
    /// track that played before it counts as played, and none is current.
    public let rows: [Row]

    public init(_ queue: PlayQueue<String>) {
        let current = queue.current?.id
        let playedUpTo = queue.sourceIndex
        rows = queue.source.enumerated().map { index, entry in
            let state: Row.State =
                if entry.id == current {
                    .current
                } else if let playedUpTo, index <= playedUpTo {
                    .played
                } else {
                    .upcoming
                }
            return Row(id: entry.id, item: entry.item, position: index + 1, state: state)
        }
    }

    /// The source's entries after the current one, in the order they play: the rows a drag can
    /// reorder (#81).
    public var rest: [Row] { rows.filter { $0.state == .upcoming } }

    /// The current track's row, to keep it in view; `nil` while a queued track plays.
    public var current: Row? { rows.first { $0.state == .current } }

    /// Every row's track, for loading their titles.
    public var items: [String] { rows.map(\.item) }

    /// The total row under the last song (#193: "[11 songs · 49 min] shall be below songs, like
    /// total row"): the count on its left, "11 songs", and the length on its right, "49 min" or
    /// "1 hr 12 min".
    public struct Total: Hashable, Sendable {
        public let count: String
        /// `nil` while the library knows none of the songs' lengths.
        public let length: String?

        /// "11 songs · 49 min", for the log and VoiceOver.
        public var text: String { [count, length].compactMap(\.self).joined(separator: " · ") }
    }

    /// The total of `songs` songs whose known lengths add up to `seconds`.
    public static func total(songs: Int, seconds: Double) -> Total {
        let count = songs == 1 ? "1 song" : "\(songs) songs"
        guard seconds.isFinite, seconds > 0 else { return Total(count: count, length: nil) }
        // Whole minutes, and never "0 min" for a short single.
        let minutes = max(Int((seconds / 60).rounded()), 1)
        let length = minutes >= 60 ? "\(minutes / 60) hr \(minutes % 60) min" : "\(minutes) min"
        return Total(count: count, length: length)
    }
}

/// Which pane the Mac's inspector shows (frame `Mac · Shelf` → Inspector, #70): Now Playing
/// while something is loaded, else the album in the middle of the shelf, one click away either
/// way.
///
/// - Nothing loaded: the album, since Now Playing would be empty.
/// - Playing something new, an album or a track from the list, shows Now Playing, as the frame
///   draws it.
/// - Otherwise the user's choice holds: rolling the shelf doesn't take Now Playing away.
public struct MacInspectorPane: Hashable, Sendable {
    public enum Pane: Hashable, Sendable {
        case nowPlaying, album
    }

    /// The pane the user chose, or that playing something new chose.
    public private(set) var chosen = Pane.nowPlaying
    /// The source last seen, by its first entry's id: each play gives the entries new ids.
    private var source: UUID?

    public init() {}

    /// The pane to show, given whether the player has a track loaded.
    public func shown(isLoaded: Bool) -> Pane {
        isLoaded ? chosen : .album
    }

    public mutating func choose(_ pane: Pane) {
        chosen = pane
    }

    /// Call when the queue changes: a new source means something new plays, so Now Playing shows.
    public mutating func queueChanged(_ queue: PlayQueue<String>) {
        let first = queue.source.first?.id
        guard first != source else { return }
        source = first
        if first != nil { chosen = .nowPlaying }
    }
}

extension LoadedLibrary {
    /// The shelf's album a playing or queued track comes from, for its cover (#70): by the
    /// album's rating key when the track knows it, else by title and artist, as a track saved by
    /// an older queue knows only its album's name. A compilation's track names its own artist,
    /// so the title alone is the last try.
    public func album(id: String?, title: String, artist: String) -> Album? {
        if let id, let album = albums.first(where: { $0.id == id }) { return album }
        guard !title.isEmpty else { return nil }
        return albums.first { $0.title == title && ($0.artistName ?? "") == artist }
            ?? albums.first { $0.title == title }
    }
}
