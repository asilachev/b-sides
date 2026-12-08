import Foundation

/// The user's private iCloud database, as the history sync sees it (#130). `CloudKitPlayHistory`
/// is the real one; tests use a fake.
public protocol PlayHistoryCloud: Sendable {
    /// Whether iCloud can be used now: an account is signed in and the container answers.
    func isAvailable() async -> Bool
    /// Saves plays; a play saved twice is the same record.
    func push(_ plays: [PlayRecord]) async throws
    /// The plays added since `token`, the token to ask from next time, and whether more wait.
    func fetch(since token: Data?) async throws -> PlayHistoryChanges
}

/// One page of changes from iCloud.
public struct PlayHistoryChanges: Sendable {
    public var plays: [PlayRecord]
    public var token: Data?
    public var moreComing: Bool

    public init(plays: [PlayRecord], token: Data?, moreComing: Bool) {
        self.plays = plays
        self.token = token
        self.moreComing = moreComing
    }
}

/// Keeps `PlayHistory` in step with iCloud (#130): fetches what other devices recorded, then
/// sends what this one recorded, in batches. Without iCloud, or when it fails, the history stays
/// on the device and the next `sync()` tries again; nothing is lost, since what waits is saved.
///
/// The demo's plays never leave the device, and an isolated debug run never syncs at all
/// (`AppPlayback` gives it no cloud), so a test run can't write into the owner's iCloud.
@MainActor
public final class PlayHistorySync {
    /// The most plays one save sends; CloudKit takes up to 400 records a request.
    static let batchSize = 200

    private let history: PlayHistory
    private let cloud: any PlayHistoryCloud
    private let logSink: @Sendable (String) -> Void
    private var running: Task<Void, Never>?
    private var again = false

    public init(history: PlayHistory, cloud: any PlayHistoryCloud, log: @escaping @Sendable (String) -> Void = PlayHistory.unifiedLog) {
        self.history = history
        self.cloud = cloud
        self.logSink = log
    }

    /// Starts a sync, or another one after the current one ends.
    public func sync() {
        if running != nil {
            again = true
            return
        }
        running = Task { [weak self] in
            await self?.run()
        }
    }

    /// Waits for the current sync. For tests.
    func idle() async {
        while let running { await running.value }
    }

    private func run() async {
        repeat {
            again = false
            await once()
        } while again && !Task.isCancelled
        running = nil
    }

    private func once() async {
        guard await cloud.isAvailable() else { return }
        do {
            var changes: PlayHistoryChanges
            repeat {
                changes = try await cloud.fetch(since: history.syncState.changeToken)
                history.merge(changes.plays.filter { !$0.isDemo })
                history.setChangeToken(changes.token)
            } while changes.moreComing
            let pending = history.pendingPlays
            // Demo plays are never marked, but a stray one is dropped rather than sent.
            history.markSynced(pending.filter(\.isDemo).map(\.id))
            let real = pending.filter { !$0.isDemo }
            for start in stride(from: 0, to: real.count, by: Self.batchSize) {
                let batch = Array(real[start..<min(start + Self.batchSize, real.count)])
                try await cloud.push(batch)
                history.markSynced(batch.map(\.id))
            }
        } catch {
            logSink("iCloud didn't sync the listening history; it stays on this device for now: \(error)")
        }
    }
}
