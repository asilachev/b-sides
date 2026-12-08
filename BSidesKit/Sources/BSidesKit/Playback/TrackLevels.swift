import Foundation

/// Where the seekprint's levels come from (#79): the server's loudness analysis, or the demo's
/// made-up levels.
public protocol TrackLevelsSource: Sendable {
    /// The track's loudness in decibels, evenly spread over it; `nil` when there's none, such as
    /// a track the server hasn't analysed, and the Now Playing pane falls back to the plain
    /// scrubber.
    func levels(for item: String) async -> [Double]?
}

/// How many levels B-Sides asks a server for per track: Plexamp's own count, enough for the
/// inspector's 50 bars and a wider window's more (docs/research.md → Plex API → Loudness levels).
public let trackLevelsSamples = 128

/// A server's loudness levels (#79), kept on disk once fetched, so a track asks the server once.
///
/// A track without levels is remembered only until the app quits: the server analyses loudness
/// in its maintenance window, so it may have them tomorrow. A failed request is not remembered.
public actor PlexTrackLevels: TrackLevelsSource {
    public let connection: PlexServerConnection
    private let cache: TrackLevelsCache?
    private var missing: Set<String> = []
    /// Requests under way, so the inspector and the mini player share one.
    private var pending: [String: Task<[Double]?, Never>] = [:]

    public init(connection: PlexServerConnection, cache: TrackLevelsCache?) {
        self.connection = connection
        self.cache = cache
    }

    public func levels(for item: String) async -> [Double]? {
        if let cached = cache?.load(item) { return cached }
        if missing.contains(item) { return nil }
        if let task = pending[item] { return await task.value }
        let task = Task<[Double]?, Never> { await self.fetch(item) }
        pending[item] = task
        let result = await task.value
        pending[item] = nil
        return result
    }

    /// Asks the server, and keeps what it said: levels on disk, "not analysed" for this run.
    private func fetch(_ item: String) async -> [Double]? {
        do {
            let levels = try await PlexServerLibrary(connection: connection)
                .levels(track: item, samples: trackLevelsSamples)
            if let levels {
                try? cache?.save(levels, for: item)
            } else {
                missing.insert(item)
            }
            return levels
        } catch {
            // Offline, or the server misbehaved: no seekprint this time, another try later.
            return nil
        }
    }
}

/// The levels on disk, one small JSON file per track under `Caches/B-Sides/Levels/<server>`
/// (#79). They're derived from the server, so they live in Caches: the system may empty it, and
/// they're fetched again. A file from another version of this format reads as missing.
public struct TrackLevelsCache: Sendable {
    /// Bump when the file changes shape; older files are then fetched again, not migrated,
    /// since the server still has them.
    static let version = 1

    public let folder: URL

    public init(folder: URL) {
        self.folder = folder
    }

    /// `Caches/B-Sides/Levels/<server>`: rating keys belong to one server.
    public static func standard(server: String) throws -> TrackLevelsCache {
        let safe = String(server.filter { $0.isLetter || $0.isNumber || $0 == "-" }.prefix(64))
        return TrackLevelsCache(
            folder: try root().appending(path: safe.isEmpty ? "_" : safe, directoryHint: .isDirectory))
    }

    /// `Caches/B-Sides/Levels`, every server's, which sign-out removes.
    public static func root() throws -> URL {
        try StorageLocation.caches().appending(path: "B-Sides/Levels", directoryHint: .isDirectory)
    }

    struct File: Codable {
        var version: Int
        var levels: [Double]
    }

    public func load(_ item: String) -> [Double]? {
        guard let data = try? Data(contentsOf: url(for: item)),
            let file = try? JSONDecoder().decode(File.self, from: data),
            file.version == Self.version, !file.levels.isEmpty
        else { return nil }
        return file.levels
    }

    public func save(_ levels: [Double], for item: String) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(File(version: Self.version, levels: levels))
        try data.write(to: url(for: item), options: .atomic)
    }

    private func url(for item: String) -> URL {
        let safe = item.filter { $0.isLetter || $0.isNumber }
        return folder.appending(path: "\(safe.isEmpty ? "_" : safe).json")
    }
}
