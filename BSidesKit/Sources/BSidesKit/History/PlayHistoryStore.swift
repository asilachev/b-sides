import Foundation

/// Where the listening history is saved (#130).
public protocol PlayHistoryStore: Sendable {
    /// Every saved play, in any order.
    func loadAll() throws -> [PlayRecord]
    /// Replaces the plays saved for `month`, a `PlayHistoryMonth` key such as `2026-12`.
    func save(_ plays: [PlayRecord], month: String) throws
    /// What the iCloud sync still has to do.
    func loadSyncState() throws -> PlayHistorySyncState
    func saveSyncState(_ state: PlayHistorySyncState) throws
}

/// What the iCloud sync still has to do, saved beside the plays.
public struct PlayHistorySyncState: Codable, Hashable, Sendable {
    /// Plays recorded here that iCloud hasn't taken yet.
    public var pending: Set<UUID>
    /// CloudKit's change token for the history's zone, archived; `nil` before the first fetch.
    public var changeToken: Data?

    public init(pending: Set<UUID> = [], changeToken: Data? = nil) {
        self.pending = pending
        self.changeToken = changeToken
    }
}

/// The month a play is filed under: its start in UTC as `yyyy-MM`, so a file's name doesn't
/// depend on the device's time zone.
public enum PlayHistoryMonth {
    public static func key(_ date: Date) -> String {
        let days = Int((date.timeIntervalSince1970 / 86_400).rounded(.down))
        let civil = CivilDate(daysSince1970: days)
        return String(format: "%04d-%02d", civil.year, civil.month)
    }
}

/// The history as versioned JSON in Application Support (#130):
///
/// - `History/plays-yyyy-MM.json`: `{"schemaVersion": n, "plays": […]}`, one file per month, so
///   recording a play rewrites one small file, not years of history;
/// - `History/sync.json`: `{"schemaVersion": n, "pending": […], "changeToken": …}`.
///
/// Unlike the library cache, the history can't be fetched again, so it stays in backups. Bump
/// `PlayHistoryFormat.current`'s version only with a step in its migrations: old files migrate,
/// never wipe (AGENTS.md → Code → Saved data is a promise). An isolated run keeps its own
/// (`StorageLocation`, #74).
public struct FilePlayHistoryStore: PlayHistoryStore {
    public let folder: URL

    public init(folder: URL) {
        self.folder = folder
    }

    /// `Application Support/B-Sides/History`.
    public static func standard() throws -> FilePlayHistoryStore {
        FilePlayHistoryStore(
            folder: try StorageLocation.applicationSupport()
                .appending(path: "B-Sides", directoryHint: .isDirectory)
                .appending(path: "History", directoryHint: .isDirectory))
    }

    public func loadAll() throws -> [PlayRecord] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? []
        var plays: [PlayRecord] = []
        for name in names.sorted() where Self.isMonthFile(name) {
            if let file = try PlayHistoryFormat.current.read(MonthFile.self, at: folder.appending(path: name)) {
                plays += file.plays
            }
        }
        return plays
    }

    public func save(_ plays: [PlayRecord], month: String) throws {
        try createFolder()
        try PlayHistoryFormat.current.write(MonthFile(plays: plays), to: folder.appending(path: "plays-\(month).json"))
    }

    public func loadSyncState() throws -> PlayHistorySyncState {
        try PlayHistoryFormat.current.read(PlayHistorySyncState.self, at: syncURL) ?? PlayHistorySyncState()
    }

    public func saveSyncState(_ state: PlayHistorySyncState) throws {
        try createFolder()
        try PlayHistoryFormat.current.write(state, to: syncURL)
    }

    private var syncURL: URL { folder.appending(path: "sync.json") }

    private func createFolder() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    /// `plays-yyyy-MM.json`, not the copies a migration or an unreadable file leaves aside.
    static func isMonthFile(_ name: String) -> Bool {
        name.hasPrefix("plays-") && name.hasSuffix(".json") && name.count == "plays-2026-12.json".count
    }

    struct MonthFile: Codable, Sendable {
        var plays: [PlayRecord]
    }
}

/// The history files' schema and migrations, read and written like the library cache's.
enum PlayHistoryFormat {
    /// Version 1 is the first (#130). Add a step for every bump; never remove one.
    static let current = LibraryFileFormat(version: 1, migrations: [])
}

/// Keeps the history in memory only: for the demo's made-up history and for tests.
public final class MemoryPlayHistoryStore: PlayHistoryStore, @unchecked Sendable {
    // Guarded by `lock`; `@unchecked` because NSLock isn't seen by the checker.
    private var months: [String: [PlayRecord]] = [:]
    private var state = PlayHistorySyncState()
    private let lock = NSLock()

    public init(_ plays: [PlayRecord] = []) {
        months = Dictionary(grouping: plays) { PlayHistoryMonth.key($0.startedAt) }
    }

    public func loadAll() throws -> [PlayRecord] { lock.withLock { months.values.flatMap { $0 } } }
    public func save(_ plays: [PlayRecord], month: String) throws { lock.withLock { months[month] = plays } }
    public func loadSyncState() throws -> PlayHistorySyncState { lock.withLock { state } }
    public func saveSyncState(_ state: PlayHistorySyncState) throws { lock.withLock { self.state = state } }
}
