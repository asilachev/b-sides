import Foundation

/// One thing B-Sides tells a Plex server about playback (#11): where a track is, that it was
/// played, or the stars the user gave it. The outbox keeps these while the server is unreachable,
/// so the type is `Codable` and saved to disk: a change must keep decoding old files (AGENTS.md →
/// Code → Saved data is a promise).
public struct PlexReport: Identifiable, Hashable, Codable, Sendable {
    public enum Kind: Hashable, Codable, Sendable {
        /// `/:/timeline`: the state and position of a track.
        case timeline(PlexTimeline)
        /// `/:/scrobble`: the track was played.
        case scrobble(ratingKey: String)
        /// `/:/rate`: Plex's rating from 0 to 10, or `nil` to clear it.
        case rating(ratingKey: String, rating: Double?)
    }

    public let id: UUID
    /// When it happened on this device. Kept for scrobbles and ratings that wait in the outbox.
    public let date: Date
    public var kind: Kind

    public init(_ kind: Kind, date: Date, id: UUID = UUID()) {
        self.id = id
        self.date = date
        self.kind = kind
    }

    var isTimeline: Bool {
        if case .timeline = kind { true } else { false }
    }

    /// The rating key a rating is for, so a newer rating replaces one still waiting.
    var ratedKey: String? {
        if case .rating(let key, _) = kind { key } else { nil }
    }
}

/// A `/:/timeline` update (the research notes on Plex's API → Reporting).
public struct PlexTimeline: Hashable, Codable, Sendable {
    /// Plex's playback states. `buffering` exists too; B-Sides doesn't report it.
    public enum State: String, Hashable, Codable, Sendable {
        case playing, paused, stopped
    }

    public var ratingKey: String
    public var state: State
    /// Position in milliseconds, as Plex counts.
    public var time: Int
    /// Length in milliseconds, when known.
    public var duration: Int?
    /// With `stopped`: another track follows, so Plex keeps the session's place.
    public var continuing: Bool
    /// `X-Plex-Session-Identifier`: one per play of a track, so its updates join one session.
    public var session: UUID

    public init(
        ratingKey: String, state: State, time: Int, duration: Int?, continuing: Bool = false,
        session: UUID
    ) {
        self.ratingKey = ratingKey
        self.state = state
        self.time = time
        self.duration = duration
        self.continuing = continuing
        self.session = session
    }

    /// Seconds as Plex's whole milliseconds.
    static func milliseconds(_ seconds: Double) -> Int {
        Int((max(0, seconds) * 1000).rounded())
    }
}

/// Where the reporter keeps updates the server hasn't taken yet, between launches (#11). One store
/// per server: rating keys only mean something on the server they came from.
public protocol PlexOutboxStore: Sendable {
    func load() throws -> [PlexReport]
    func save(_ reports: [PlexReport]) throws
}

/// Keeps the outbox as versioned JSON in Application Support, which survives updates.
public struct FilePlexOutboxStore: PlexOutboxStore {
    /// The file's format. Bump it only with a migration for older files.
    static let version = 1

    private struct File: Codable {
        var version: Int
        var reports: [PlexReport]
    }

    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    /// `Application Support/B-Sides/plex-outbox-<server>.json`, for the server with this machine
    /// identifier.
    public static func standard(serverID: String) throws -> FilePlexOutboxStore {
        let safe = serverID.filter { $0.isLetter || $0.isNumber || $0 == "-" }
        return FilePlexOutboxStore(url: try standardFolder().appending(path: "plex-outbox-\(safe).json"))
    }

    /// `Application Support/B-Sides`, where every server's outbox lives.
    public static func standardFolder() throws -> URL {
        try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil,
            create: true
        ).appending(path: "B-Sides", directoryHint: .isDirectory)
    }

    /// Deletes every server's outbox in `folder`, with any unreadable copy set aside, and
    /// nothing else: sign-out leaves no waiting updates behind (#58, docs/decisions.md).
    public static func removeEvery(in folder: URL) throws {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: folder.path(percentEncoded: false)) else { return }
        for url in try fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        where url.lastPathComponent.hasPrefix("plex-outbox-") {
            try fileManager.removeItem(at: url)
        }
    }

    public func load() throws -> [PlexReport] {
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else {
            return []
        }
        let data = try Data(contentsOf: url)
        do {
            return try JSONDecoder().decode(File.self, from: data).reports
        } catch {
            // Keep a file we can't read rather than let the next save overwrite it, so a fix can
            // still migrate it (AGENTS.md → Saved data is a promise).
            let stamp = Int(Date().timeIntervalSince1970)
            let aside = url.deletingPathExtension()
                .appendingPathExtension("unreadable-\(stamp).json")
            try? FileManager.default.moveItem(at: url, to: aside)
            throw error
        }
    }

    public func save(_ reports: [PlexReport]) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        let data = try JSONEncoder().encode(File(version: Self.version, reports: reports))
        try data.write(to: url, options: .atomic)
    }
}
