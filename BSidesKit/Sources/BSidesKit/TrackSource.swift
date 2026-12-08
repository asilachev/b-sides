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
    /// The stream: a file on disk, or the server's, with no token in it (#187). Errors are still
    /// logged through `PlexToken.redacting(_:)`, in case a URL from elsewhere carries one.
    public let streamURL: URL
    /// What the request for `streamURL` must send, such as the Plex token (#187): next to the
    /// URL, never in it, so the system's network logs can't show it.
    public let streamHeaders: StreamHeaders
    /// The album's rating key, when the library knows it, for the cover (#70).
    public let albumID: String?

    public init(
        item: String, title: String, artist: String, album: String, duration: Double?,
        streamURL: URL, streamHeaders: StreamHeaders = .none, albumID: String? = nil
    ) {
        self.item = item
        self.title = title
        self.artist = artist
        self.album = album
        self.duration = duration
        self.streamURL = streamURL
        self.streamHeaders = streamHeaders
        self.albumID = albumID
    }

    /// The request that fetches the stream, headers and all, for the audio cache (#128, #187).
    public var streamRequest: URLRequest { streamHeaders.request(for: streamURL) }
}

/// HTTP header fields a stream needs, such as `X-Plex-Token` (#187), carried next to its URL.
///
/// It prints the fields' names only, never their values, for the same reason `PlexToken` prints
/// a placeholder: the token must never reach logs or crash text (AGENTS.md → Ground rules).
public struct StreamHeaders: Hashable, Sendable, CustomStringConvertible,
    CustomDebugStringConvertible, CustomReflectable
{
    /// The fields, values included: only for the request itself.
    public let fields: [String: String]

    public init(_ fields: [String: String] = [:]) {
        self.fields = fields
    }

    /// The token as Plex's own clients send it, and as every library request does
    /// (`PlexClientIdentity`).
    public init(token: PlexToken) {
        self.init(["X-Plex-Token": token.value])
    }

    /// No headers, as for a file on disk or the demo's.
    public static let none = StreamHeaders()

    public var isEmpty: Bool { fields.isEmpty }

    /// A request for `url` with these fields. A file URL takes none.
    public func request(for url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        if !url.isFileURL {
            for (name, value) in fields { request.setValue(value, forHTTPHeaderField: name) }
        }
        return request
    }

    public var description: String { "StreamHeaders(\(fields.keys.sorted().joined(separator: ", ")))" }
    public var debugDescription: String { description }
    /// `dump` and the debugger's variable view use this, so they don't show a value either.
    public var customMirror: Mirror { Mirror(self, children: []) }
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
