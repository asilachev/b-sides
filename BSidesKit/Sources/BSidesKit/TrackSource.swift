import Foundation

/// Turns a queued item, a Plex rating key, into something to play (#9). The Plex client
/// implements it with `PlexStream`; tests use a fake.
public protocol TrackSource: Sendable {
    func track(for item: String) async throws -> PlayableTrack
}

/// A track ready to play: what Now Playing shows, and the stream to play.
public struct PlayableTrack: Hashable, Sendable {
    /// The queue item this track was made from.
    public let item: String
    public let title: String
    public let artist: String
    public let album: String
    /// In seconds, when the library knows it; the engine reports it once the stream loads.
    public let duration: Double?
    /// Carries the Plex token in its query (AGENTS.md → Ground rules): never log or show it as
    /// is; `PlexToken.redacting(_:)` hides it.
    public let streamURL: URL
    /// The album's rating key, when the library knows it, for the cover (#70).
    public let albumID: String?

    public init(
        item: String, title: String, artist: String, album: String, duration: Double?,
        streamURL: URL, albumID: String? = nil
    ) {
        self.item = item
        self.title = title
        self.artist = artist
        self.album = album
        self.duration = duration
        self.streamURL = streamURL
        self.albumID = albumID
    }
}

/// Where the player keeps the queue between launches (docs/design.md → The queue).
public protocol QueueStore: Sendable {
    func load() throws -> PlayQueue<String>?
    func save(_ queue: PlayQueue<String>) throws
}

/// Keeps the queue as JSON in a file, by default in Application Support, which survives updates.
///
/// The file is `PlayQueue`'s `Codable` form: a change to that type must keep decoding old files
/// (AGENTS.md → Code → Saved data is a promise).
public struct FileQueueStore: QueueStore {
    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    /// `Application Support/B-Sides/queue.json`.
    public static func standard() throws -> FileQueueStore {
        let folder = try StorageLocation.applicationSupport().appending(path: "B-Sides", directoryHint: .isDirectory)
        return FileQueueStore(url: folder.appending(path: "queue.json"))
    }

    public func load() throws -> PlayQueue<String>? {
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else {
            return nil
        }
        let data = try Data(contentsOf: url)
        do {
            return try JSONDecoder().decode(PlayQueue<String>.self, from: data)
        } catch {
            // Keep a file we can't read rather than let the next save overwrite it, so a fix can
            // still migrate it (AGENTS.md → Saved data is a promise).
            let stamp = Int(Date().timeIntervalSince1970)
            let aside = url.deletingLastPathComponent()
                .appending(path: "queue-unreadable-\(stamp).json")
            try? FileManager.default.moveItem(at: url, to: aside)
            throw error
        }
    }

    public func save(_ queue: PlayQueue<String>) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try JSONEncoder().encode(queue).write(to: url, options: .atomic)
    }
}
