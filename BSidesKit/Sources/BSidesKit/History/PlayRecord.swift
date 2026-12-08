import Foundation

/// One play of one track, as the listening history keeps it (#130): what played, when, for how
/// long, and whether the listener heard it out or skipped it.
///
/// It is saved on the device and, when iCloud is on, in the user's own private iCloud database
/// (docs/decisions.md → 2026-12-08 · Listening history in the user's iCloud). Saved plays are a
/// promise: a field added later must be optional, so every older file and record still decodes
/// (AGENTS.md → Code → Saved data is a promise).
public struct PlayRecord: Identifiable, Hashable, Codable, Sendable {
    /// Unique across every device, so the same play synced twice is kept once.
    public var id: UUID
    /// The track's rating key on its server.
    public var trackKey: String
    public var title: String
    public var artist: String
    public var album: String
    /// The album's rating key, for its cover.
    public var albumKey: String?
    /// The album's first genre, when the library knows it.
    public var genre: String?
    /// Where it played from: `demo`, or `server:<machine id>`.
    public var library: String
    /// When playback of the track began.
    public var startedAt: Date
    /// Seconds actually heard: seeks and pauses don't count.
    public var listened: Double
    /// The track's length in seconds, when known.
    public var duration: Double?
    /// Whether it played to the end (`PlayRecorder.finishedFraction`); otherwise it was skipped.
    public var finished: Bool

    public init(
        id: UUID = UUID(), trackKey: String, title: String, artist: String, album: String,
        albumKey: String? = nil, genre: String? = nil, library: String, startedAt: Date,
        listened: Double, duration: Double? = nil, finished: Bool
    ) {
        self.id = id
        self.trackKey = trackKey
        self.title = title
        self.artist = artist
        self.album = album
        self.albumKey = albumKey
        self.genre = genre
        self.library = library
        self.startedAt = startedAt
        self.listened = listened
        self.duration = duration
        self.finished = finished
    }

    /// A play the listener moved on from before the end.
    public var skipped: Bool { !finished }

    /// Whether it came from the made-up demo library, which never syncs or counts with real plays.
    public var isDemo: Bool { library == Self.demoLibrary }

    /// The `library` of plays from the demo.
    public static let demoLibrary = "demo"
}
