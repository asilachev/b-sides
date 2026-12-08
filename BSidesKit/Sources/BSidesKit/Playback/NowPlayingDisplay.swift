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

/// The queue as the Mac's Up Next shows it (frame `Mac · Shelf` → Inspector Queue, #70;
/// docs/design.md → The queue): first what the user queued ("YOUR QUEUE"), then the rest of the
/// source ("NEXT FROM"), in the order they will play. The current track isn't in either, since
/// Now Playing shows it, and neither is what already played.
public struct QueueDisplay: Hashable, Sendable {
    public struct Row: Identifiable, Hashable, Sendable {
        /// The queue entry, which a click jumps to.
        public let id: UUID
        /// The track's rating key.
        public let item: String
        /// Where the entry sits in the source, from 1; `nil` in up next.
        public let position: Int?

        /// The number the row shows, "03": the track's number on its album when the library
        /// knows it, else its place in the source.
        public func number(trackNumber: Int?) -> String {
            guard let value = trackNumber ?? position else { return "" }
            return String(format: "%02d", value)
        }
    }

    /// What the user queued, in the order it plays.
    public let upNext: [Row]
    /// The source's entries after the current one, in the order they play after up next.
    public let rest: [Row]

    public init(_ queue: PlayQueue<String>) {
        upNext = queue.upNext.map { Row(id: $0.id, item: $0.item, position: nil) }
        rest = queue.rest.indices.map { index in
            Row(id: queue.source[index].id, item: queue.source[index].item, position: index + 1)
        }
    }

    /// Nothing plays after the current track.
    public var isEmpty: Bool { upNext.isEmpty && rest.isEmpty }

    /// Every row's track, for loading their titles.
    public var items: [String] { (upNext + rest).map(\.item) }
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
