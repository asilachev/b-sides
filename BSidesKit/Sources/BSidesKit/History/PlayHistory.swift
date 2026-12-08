import Foundation
import Observation
import os

/// The listening history (#130): every play recorded on this device or synced from the user's
/// other devices, oldest first, saved by a `PlayHistoryStore` and, when iCloud is on, kept in
/// step with the user's private iCloud database by `PlayHistorySync`.
@MainActor
@Observable
public final class PlayHistory {
    /// Every play, oldest first.
    public private(set) var plays: [PlayRecord] = []
    /// Bumped on every change, so a view recomputes its statistics once per change.
    public private(set) var revision = 0

    @ObservationIgnored private var store: (any PlayHistoryStore)?
    @ObservationIgnored private var ids: Set<UUID> = []
    @ObservationIgnored private let logSink: @Sendable (String) -> Void
    /// What iCloud still has to take, saved with the plays.
    @ObservationIgnored public private(set) var syncState = PlayHistorySyncState()

    /// Loads what `store` holds. Without a store the history lives in memory only.
    public init(store: (any PlayHistoryStore)?, log: @escaping @Sendable (String) -> Void = PlayHistory.unifiedLog) {
        self.store = store
        self.logSink = log
        guard let store else { return }
        do {
            let loaded = try store.loadAll()
            plays = Self.unique(loaded).sorted { $0.startedAt < $1.startedAt }
            ids = Set(plays.map(\.id))
            syncState = try store.loadSyncState()
        } catch {
            // Such as a file a newer build wrote: saving now would overwrite it, so this launch
            // keeps what it records in memory (AGENTS.md → Code → Saved data is a promise).
            self.store = nil
            log("Couldn't load the listening history, so this launch won't save it: \(error)")
        }
    }

    public nonisolated static let unifiedLog: @Sendable (String) -> Void = { message in
        Logger(subsystem: "com.silachev.bsides", category: "history").error("\(message, privacy: .public)")
    }

    /// Adds a play recorded here, saves its month, and marks it for iCloud unless it's the demo's.
    public func record(_ play: PlayRecord) {
        guard insert([play]) else { return }
        save(months: [PlayHistoryMonth.key(play.startedAt)])
        if !play.isDemo {
            syncState.pending.insert(play.id)
            saveSyncState()
        }
    }

    /// Adds plays from iCloud; plays already here are kept as they are.
    public func merge(_ incoming: [PlayRecord]) {
        let fresh = Self.unique(incoming).filter { !ids.contains($0.id) }
        guard insert(fresh) else { return }
        save(months: Set(fresh.map { PlayHistoryMonth.key($0.startedAt) }))
    }

    /// The plays iCloud still has to take.
    public var pendingPlays: [PlayRecord] {
        guard !syncState.pending.isEmpty else { return [] }
        return plays.filter { syncState.pending.contains($0.id) }
    }

    /// iCloud took `sent`.
    public func markSynced(_ sent: some Sequence<UUID>) {
        syncState.pending.subtract(sent)
        saveSyncState()
    }

    /// Keeps the zone's change token after a fetch.
    public func setChangeToken(_ token: Data?) {
        syncState.changeToken = token
        saveSyncState()
    }

    /// Replaces everything in memory, for the demo's made-up history. Nothing is saved: a history
    /// made this way must have no store.
    public func replaceForDemo(_ plays: [PlayRecord]) {
        precondition(store == nil, "The made-up history must never reach a saved history")
        self.plays = plays.sorted { $0.startedAt < $1.startedAt }
        ids = Set(plays.map(\.id))
        revision += 1
    }

    // MARK: Helpers

    /// Inserts plays in order; returns whether anything was added.
    private func insert(_ new: [PlayRecord]) -> Bool {
        let new = new.filter { !ids.contains($0.id) }
        guard !new.isEmpty else { return false }
        ids.formUnion(new.map(\.id))
        if let last = plays.last, new.allSatisfy({ $0.startedAt >= last.startedAt }) {
            plays += new.sorted { $0.startedAt < $1.startedAt }
        } else {
            plays = (plays + new).sorted { $0.startedAt < $1.startedAt }
        }
        revision += 1
        return true
    }

    private func save(months: Set<String>) {
        guard let store else { return }
        for month in months {
            let inMonth = plays.filter { PlayHistoryMonth.key($0.startedAt) == month }
            do {
                try store.save(inMonth, month: month)
            } catch {
                log("Couldn't save the listening history for \(month): \(error)")
            }
        }
    }

    private func saveSyncState() {
        guard let store else { return }
        do {
            try store.saveSyncState(syncState)
        } catch {
            log("Couldn't save the history's sync state: \(error)")
        }
    }

    private static func unique(_ plays: [PlayRecord]) -> [PlayRecord] {
        var seen = Set<UUID>()
        return plays.filter { seen.insert($0.id).inserted }
    }

    private func log(_ message: String) {
        logSink(message)
    }
}
