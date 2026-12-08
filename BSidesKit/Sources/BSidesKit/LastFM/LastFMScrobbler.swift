import Foundation
import os

/// What waits to go to Last.fm while it can't be reached: scrobbles and loves. "Now playing"
/// never waits: by the time Last.fm answers again the track has moved on.
public enum LastFMPending: Hashable, Sendable, Codable {
    case scrobble(LastFMScrobble)
    case love(artist: String, track: String, loved: Bool)
}

/// Where the Last.fm outbox is saved between launches.
public protocol LastFMOutboxStore: Sendable {
    func load() throws -> [LastFMPending]
    func save(_ pending: [LastFMPending]) throws
}

/// The outbox as versioned JSON, `Application Support/B-Sides/lastfm-outbox.json`. Bump
/// `version` only with a migration step (AGENTS.md → Code → Saved data is a promise).
public struct FileLastFMOutboxStore: LastFMOutboxStore {
    public let url: URL
    static let format = LibraryFileFormat(version: 1, migrations: [])

    public init(url: URL) {
        self.url = url
    }

    public static func standard() throws -> FileLastFMOutboxStore {
        FileLastFMOutboxStore(
            url: try StorageLocation.applicationSupport()
                .appending(path: "B-Sides", directoryHint: .isDirectory)
                .appending(path: "lastfm-outbox.json"))
    }

    struct Contents: Codable, Sendable {
        var pending: [LastFMPending]
    }

    public func load() throws -> [LastFMPending] {
        try Self.format.read(Contents.self, at: url)?.pending ?? []
    }

    public func save(_ pending: [LastFMPending]) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Self.format.write(Contents(pending: pending), to: url)
    }
}

/// The outbox in memory, for tests.
public final class InMemoryLastFMOutboxStore: LastFMOutboxStore, @unchecked Sendable {
    // @unchecked: `pending` is only touched under `lock`.
    private let lock = NSLock()
    private var pending: [LastFMPending]

    public init(_ pending: [LastFMPending] = []) {
        self.pending = pending
    }

    public func load() throws -> [LastFMPending] { lock.withLock { pending } }
    public func save(_ pending: [LastFMPending]) throws { lock.withLock { self.pending = pending } }
}

/// Tells Last.fm what the user plays (#129), from the same `PlayEvent`s the listening history
/// records (#130), once the user connected an account; nothing is sent otherwise.
///
/// - **Now playing:** `track.updateNowPlaying` when a track starts. Not retried.
/// - **Scrobbles,** by Last.fm's rules (https://www.last.fm/api/scrobbling): the track is longer
///   than 30 seconds, and was heard for half its length or 4 minutes, whichever comes first.
///   Seconds heard, not the position, so seeking to the end doesn't count.
/// - **Offline:** scrobbles and loves wait in a saved outbox, oldest first, and go in batches of
///   up to 50 when Last.fm answers again: on the next play, or `flush()`.
/// - **A revoked session** stops sending; what waits stays until the user connects again.
/// - The demo's plays are never sent: they're made up.
@MainActor
public final class LastFMScrobbler {
    public static let minimumLength: Double = 30
    public static let enoughListening: Double = 240
    /// The most the outbox keeps, oldest dropped first, so a Last.fm that never answers can't fill
    /// the disk.
    static let capacity = 5_000

    public let client: LastFMClient
    public private(set) var session: LastFMSession
    /// Whether Last.fm refused the session: the user has to connect again.
    public private(set) var needsReconnect = false
    /// What waits, oldest first.
    public private(set) var outbox: [LastFMPending] = []

    private let store: (any LastFMOutboxStore)?
    private let logSink: @Sendable (String) -> Void
    private var draining: Task<Void, Never>?
    private var again = false
    /// How many items at the front of the outbox are being sent now; nothing else touches them.
    private var inFlight = 0

    public init(
        client: LastFMClient, session: LastFMSession, store: (any LastFMOutboxStore)?,
        log: @escaping @Sendable (String) -> Void = LastFMScrobbler.unifiedLog
    ) {
        self.client = client
        self.session = session
        self.store = store
        self.logSink = log
        do {
            outbox = try store?.load() ?? []
        } catch {
            log("Couldn't load the Last.fm outbox: \(error)")
        }
        if !outbox.isEmpty { kick() }
    }

    public nonisolated static let unifiedLog: @Sendable (String) -> Void = { message in
        Logger(subsystem: "com.silachev.bsides", category: "lastfm").error("\(message, privacy: .public)")
    }

    /// Whether a play counts as a scrobble.
    public static func counts(_ play: PlayRecord) -> Bool {
        guard !play.isDemo else { return false }
        if let duration = play.duration {
            guard duration > minimumLength else { return false }
            return play.listened >= min(duration / 2, enoughListening)
        }
        // Without a length the 30-second rule can't be checked: only a long listen counts.
        return play.listened >= enoughListening
    }

    /// Follows the player's events.
    public func handle(_ event: PlayEvent) {
        switch event {
        case .started(let now):
            guard now.library != PlayRecord.demoLibrary, !needsReconnect else { return }
            let session = session
            let client = client
            Task { [weak self] in
                do {
                    try await client.updateNowPlaying(
                        artist: now.artist, track: now.title, album: now.album,
                        duration: now.duration.map { Int($0.rounded()) }, session: session)
                } catch let error as LastFMError {
                    self?.noticed(error)
                } catch {}
                // A good moment to send what waited.
                self?.kick()
            }
        case .recorded(let play):
            guard Self.counts(play) else { return }
            enqueue(.scrobble(LastFMScrobble(
                artist: play.artist, track: play.title, album: play.album,
                timestamp: Int(play.startedAt.timeIntervalSince1970),
                duration: play.duration.map { Int($0.rounded()) })))
        }
    }

    /// Loves or unloves a track, as when the user rates it (Settings → Love rated tracks).
    public func love(artist: String, track: String, loved: Bool) {
        // A newer love for the same track replaces one still waiting (not one being sent).
        outbox = outbox.enumerated().filter { index, item in
            guard index >= inFlight, case .love(let a, let t, _) = item else { return true }
            return a != artist || t != track
        }.map(\.element)
        enqueue(.love(artist: artist, track: track, loved: loved))
    }

    /// Sends what waits, such as when the network or the app comes back.
    public func flush() {
        kick()
    }

    /// Waits until nothing more can be sent now. For tests.
    func idle() async {
        while let draining { await draining.value }
    }

    // MARK: The outbox

    private func enqueue(_ item: LastFMPending) {
        outbox.append(item)
        if outbox.count > Self.capacity {
            outbox.removeSubrange(inFlight..<(inFlight + min(outbox.count - Self.capacity, outbox.count - inFlight)))
        }
        save()
        kick()
    }

    private func kick() {
        guard !needsReconnect, !outbox.isEmpty else { return }
        if draining != nil {
            again = true
            return
        }
        draining = Task { [weak self] in await self?.drain() }
    }

    private func drain() async {
        repeat {
            again = false
            sending: while let first = outbox.first, !needsReconnect {
                let batch: [LastFMPending]
                do {
                    switch first {
                    case .scrobble:
                        let scrobbles = outbox.prefix(LastFMClient.batchSize).prefix { item in
                            if case .scrobble = item { return true } else { return false }
                        }
                        batch = Array(scrobbles)
                        inFlight = batch.count
                        try await client.scrobble(
                            batch.compactMap { if case .scrobble(let s) = $0 { s } else { nil } },
                            session: session)
                    case .love(let artist, let track, let loved):
                        batch = [first]
                        inFlight = 1
                        try await client.love(artist: artist, track: track, loved: loved, session: session)
                    }
                } catch let error as LastFMError {
                    inFlight = 0
                    noticed(error)
                    if error.isTemporary || error.needsReconnect { break sending }
                    // Refused for good, such as a track Last.fm doesn't know: it's dropped.
                    log("Last.fm refused an update, so it's dropped: \(error)")
                    outbox.removeFirst()
                    save()
                    continue
                } catch {
                    inFlight = 0
                    break sending
                }
                inFlight = 0
                outbox.removeFirst(batch.count)
                save()
            }
        } while again && !needsReconnect && !Task.isCancelled
        draining = nil
    }

    private func noticed(_ error: LastFMError) {
        if error.needsReconnect {
            needsReconnect = true
            log("Last.fm refused the session; connect again in Settings")
        }
    }

    private func save() {
        do {
            try store?.save(outbox)
        } catch {
            log("Couldn't save the Last.fm outbox: \(error)")
        }
    }

    private func log(_ message: String) {
        logSink(message)
    }
}
