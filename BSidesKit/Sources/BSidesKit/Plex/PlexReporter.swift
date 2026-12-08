import Foundation
import Observation
import os

/// Tells a Plex server what B-Sides plays, so it shows the session, resumes it and counts plays,
/// and writes back the stars the user gives (#11). It watches `Player` the way `NowPlaying` does,
/// so the playback rules stay in `Player`.
///
/// - **Timeline:** `/:/timeline` on every change of state (playing, paused, stopped) and on a
///   seek, and every `interval` seconds while playing (the research notes on Plex's API →
///   Reporting). A track that isn't playing yet, such as the queue restored paused at launch,
///   isn't reported until it plays.
/// - **Played:** `/:/scrobble` when a track leaves, by ending or a skip, having reached
///   `playedFraction` of its length. The last progress tick of a finished track lands up to half a
///   second before its end, so "reached the end" can't be exact; 90 % also counts a track skipped
///   during its fade-out or a long silence, which the listener did hear.
/// - **Offline:** every update goes through an outbox, sent oldest first. When the server can't be
///   reached the outbox waits, saved by `PlexOutboxStore`, and is sent when the server answers
///   again: on the next update or `flush()`. Scrobbles and ratings wait with their dates;
///   timelines are only a position, so just the latest one waits, as `stopped`, and a stream of
///   stale "playing" updates is never replayed.
@MainActor
public final class PlexReporter {
    /// Seconds between timeline updates while playing ("every 10 seconds on a LAN/WAN").
    public static let interval: TimeInterval = 10
    /// How far into a track playback has to get for the track to count as played.
    public static let playedFraction = 0.9
    /// A position further than this, in seconds, from where playback should be is a seek.
    static let seekTolerance: TimeInterval = 1.5
    /// A rating that waited longer than this carries its date, `ratedAt`.
    static let ratedAtAge: TimeInterval = 5 * 60
    /// The most reports the outbox keeps; the oldest go first, so a server that never comes back
    /// can't fill the disk.
    static let capacity = 1000

    /// What the reporter reads from the player.
    struct Snapshot: Hashable {
        /// The queue's current entry, and its rating key.
        var entry: UUID?
        var item: String?
        /// The track the player shows, which lags behind the entry while the next one loads.
        var trackItem: String?
        var status: Player.Status
        var elapsed: Double
        var duration: Double?
        /// `Player.trackStarts`: a change on the same entry is the track playing again with
        /// repeat one, a new play (#77).
        var start = 0
    }

    /// The track being reported.
    private struct Play {
        let entry: UUID
        let ratingKey: String
        let start: Int
        let session = UUID()
        var state: PlexTimeline.State
        var elapsed: Double
        var duration: Double?
        var sentAt: Date
    }

    private enum Outcome {
        /// Sent, or refused for good, such as a deleted track: either way it leaves the outbox.
        case done
        /// The server can't take it now: it waits.
        case wait
    }

    private let connection: any PlexRequestSending
    private let store: (any PlexOutboxStore)?
    private let now: @Sendable () -> Date
    private let logSink: @Sendable (String) -> Void
    private var watching: Task<Void, Never>?

    /// What the server hasn't taken yet, oldest first.
    private(set) var outbox: [PlexReport] = []
    /// The ids the store holds, so removing one of them saves again.
    private var saved: Set<UUID> = []
    private var playing: Play?
    private var lastSnapshotAt: Date?
    private var draining: Task<Void, Never>?
    private var drainAgain = false
    private var inFlight: UUID?

    /// Watches `player` and reports to `connection`'s server.
    ///
    /// - Parameters:
    ///   - store: where updates wait while the server is unreachable, one per server
    ///     (`FilePlexOutboxStore.standard(serverID:)`); what it holds is sent now.
    ///   - now: the clock, for the timeline's cadence and the dates of what waits.
    ///   - log: where diagnostics go; every message is redacted first.
    public convenience init(
        player: Player,
        connection: any PlexRequestSending,
        store: (any PlexOutboxStore)?,
        now: @escaping @Sendable () -> Date = Date.init,
        log: @escaping @Sendable (String) -> Void = PlexReporter.unifiedLog
    ) {
        self.init(connection: connection, store: store, now: now, log: log)
        watching = Task { [weak self] in
            let snapshots = Observations { @MainActor [player] in
                Snapshot(
                    entry: player.queue.current?.id, item: player.queue.current?.item,
                    trackItem: player.track?.item, status: player.status,
                    elapsed: player.elapsed, duration: player.duration, start: player.trackStarts
                )
            }
            for await snapshot in snapshots {
                self?.observe(snapshot)
            }
        }
    }

    /// Without a player, so tests drive `observe` themselves.
    init(
        connection: any PlexRequestSending,
        store: (any PlexOutboxStore)?,
        now: @escaping @Sendable () -> Date,
        log: @escaping @Sendable (String) -> Void
    ) {
        self.connection = connection
        self.store = store
        self.now = now
        self.logSink = log
        do {
            outbox = try store?.load() ?? []
            saved = Set(outbox.map(\.id))
            // Whatever played at the last launch has stopped since.
            keepOnlyLatestTimeline()
        } catch {
            self.log("Couldn't load the Plex outbox: \(error)")
        }
        if !outbox.isEmpty { kick() }
    }

    isolated deinit {
        watching?.cancel()
        draining?.cancel()
    }

    public nonisolated static let unifiedLog: @Sendable (String) -> Void = { message in
        Logger(subsystem: "com.silachev.bsides", category: "plex-reporting")
            .error("\(message, privacy: .public)")
    }

    // MARK: Ratings

    /// Rates a track or an album: `stars` from 0 to 5, in halves, or `nil` to clear the rating.
    public func rate(ratingKey: String, stars: Double?) {
        enqueue(.rating(ratingKey: ratingKey, rating: Self.plexRating(stars: stars)))
    }

    /// Plex rates from 0 to 10 and shows it as five stars, so a star is 2 points.
    static func plexRating(stars: Double?) -> Double? {
        stars.map { min(10, max(0, ($0 * 2).rounded())) }
    }

    // MARK: Sending

    /// Sends what waits, such as when the network comes back or the app returns to the foreground.
    /// The track playing now is sent as it is, so a position saved while offline doesn't stop it.
    public func flush() {
        if let playing, playing.state == .playing {
            self.playing?.sentAt = now()
            enqueue(.timeline(timeline(playing, state: .playing)))
        } else {
            kick()
        }
    }

    /// Waits until the outbox has nothing left it can send now. For tests.
    func idle() async {
        while let draining { await draining.value }
    }

    // MARK: Following the player

    /// Reports what changed since the last snapshot. `internal` so tests can drive it.
    func observe(_ snapshot: Snapshot) {
        let time = now()
        let sinceLast = lastSnapshotAt.map { time.timeIntervalSince($0) } ?? 0
        lastSnapshotAt = time

        if var play = playing {
            if snapshot.entry != play.entry || snapshot.start != play.start || snapshot.status == .stopped {
                finish(play, continuing: snapshot.entry != nil && snapshot.status != .stopped)
                playing = nil
            } else {
                // While the same entry reloads, there's nothing new to say.
                guard let state = Self.state(snapshot.status) else { return }
                if let duration = snapshot.duration { play.duration = duration }
                let expected = play.state == .playing && state == .playing ? sinceLast : 0
                let jumped = abs(snapshot.elapsed - play.elapsed - expected) > Self.seekTolerance
                let changed = state != play.state
                play.elapsed = snapshot.elapsed
                play.state = state
                let due = state == .playing && time.timeIntervalSince(play.sentAt) >= Self.interval
                if changed || jumped || due {
                    play.sentAt = time
                    enqueue(.timeline(timeline(play, state: state)))
                }
                playing = play
                return
            }
        }

        // Nothing reported: start once the current entry's own track plays.
        guard snapshot.status == .playing, let entry = snapshot.entry, let item = snapshot.item,
            snapshot.trackItem == item
        else { return }
        let play = Play(
            entry: entry, ratingKey: item, start: snapshot.start, state: .playing, elapsed: snapshot.elapsed,
            duration: snapshot.duration, sentAt: time
        )
        playing = play
        enqueue(.timeline(timeline(play, state: .playing)))
    }

    private static func state(_ status: Player.Status) -> PlexTimeline.State? {
        switch status {
        case .playing: .playing
        case .paused: .paused
        case .stopped: .stopped
        case .loading: nil
        }
    }

    /// The track left: it stopped where it was, and counts as played if it got far enough.
    private func finish(_ play: Play, continuing: Bool) {
        var stopped = timeline(play, state: .stopped)
        stopped.continuing = continuing
        enqueue(.timeline(stopped))
        if let duration = play.duration, duration > 0,
            play.elapsed >= duration * Self.playedFraction
        {
            enqueue(.scrobble(ratingKey: play.ratingKey))
        }
    }

    private func timeline(_ play: Play, state: PlexTimeline.State) -> PlexTimeline {
        PlexTimeline(
            ratingKey: play.ratingKey, state: state, time: PlexTimeline.milliseconds(play.elapsed),
            duration: play.duration.map(PlexTimeline.milliseconds), session: play.session
        )
    }

    // MARK: The outbox

    private func enqueue(_ kind: PlexReport.Kind) {
        let report = PlexReport(kind, date: now())
        // A newer position or rating for the same item makes a waiting one pointless; a play of
        // the same track that started again (repeat one, #77) keeps the old play's stop.
        switch kind {
        case .timeline(let timeline):
            outbox.removeAll {
                guard $0.id != inFlight, case .timeline(let old) = $0.kind else { return false }
                return old.ratingKey == timeline.ratingKey && old.session == timeline.session
            }
        case .rating(let key, _):
            outbox.removeAll { $0.id != inFlight && $0.ratedKey == key }
        case .scrobble:
            break
        }
        outbox.append(report)
        if outbox.count > Self.capacity {
            outbox.removeFirst(outbox.count - Self.capacity)
        }
        // Scrobbles and ratings are saved before they're sent, so a crash can't lose them; a
        // timeline only once the server is away, or when it replaces one that was saved.
        if !report.isTimeline || !saved.isSubset(of: outbox.map(\.id)) { save() }
        kick()
    }

    /// Starts sending, or sends again once the current pass ends.
    private func kick() {
        if draining != nil {
            drainAgain = true
            return
        }
        draining = Task { [weak self] in await self?.drain() }
    }

    private func drain() async {
        repeat {
            drainAgain = false
            sending: while let report = outbox.first {
                inFlight = report.id
                let outcome = await deliver(report)
                inFlight = nil
                switch outcome {
                case .done:
                    outbox.removeAll { $0.id == report.id }
                    if saved.contains(report.id) { save() }
                case .wait:
                    keepOnlyLatestTimeline()
                    save()
                    break sending
                }
            }
        } while drainAgain && !Task.isCancelled
        draining = nil
    }

    /// While the server is away, only where playback last was matters, and it's no longer
    /// playing by the time it's sent.
    private func keepOnlyLatestTimeline() {
        guard let latest = outbox.last(where: \.isTimeline) else { return }
        outbox.removeAll { $0.isTimeline && $0.id != latest.id }
        outbox = outbox.map { report in
            guard case .timeline(var timeline) = report.kind, timeline.state != .stopped else {
                return report
            }
            timeline.state = .stopped
            var stopped = report
            stopped.kind = .timeline(timeline)
            return stopped
        }
    }

    private func save() {
        guard let store else { return }
        do {
            try store.save(outbox)
            saved = Set(outbox.map(\.id))
        } catch {
            log("Couldn't save the Plex outbox: \(error)")
        }
    }

    // MARK: Requests

    private func deliver(_ report: PlexReport) async -> Outcome {
        let withDate = now().timeIntervalSince(report.date) > Self.ratedAtAge
        do {
            try await send(report, ratedAt: withDate)
            return .done
        } catch PlexError.unexpectedStatus(400) where withDate && report.ratedKey != nil {
            // A device clock ahead of the server's makes `ratedAt` "in the future", which Plex
            // refuses: send the rating without its date.
            return await deliverOnce(report)
        } catch {
            return outcome(of: error, for: report)
        }
    }

    private func deliverOnce(_ report: PlexReport) async -> Outcome {
        do {
            try await send(report, ratedAt: false)
            return .done
        } catch {
            return outcome(of: error, for: report)
        }
    }

    private func outcome(of error: any Error, for report: PlexReport) -> Outcome {
        switch error {
        case PlexError.serverUnreachable, PlexError.serverStartingUp, PlexError.unauthorized,
            is CancellationError:
            // The server may take it later: after it starts up, or after the user signs in again.
            return .wait
        default:
            log("Plex didn't take an update, so it's dropped: \(error)")
            return .done
        }
    }

    /// Sends `report` as Plex's API has it (the research notes on Plex's API → Reporting): the
    /// timeline as `POST`, the scrobble and the rating as `PUT`, all with query parameters.
    private func send(_ report: PlexReport, ratedAt: Bool) async throws {
        let library = URLQueryItem(name: "identifier", value: "com.plexapp.plugins.library")
        switch report.kind {
        case .timeline(let timeline):
            var query = [
                URLQueryItem(name: "ratingKey", value: timeline.ratingKey),
                URLQueryItem(name: "key", value: "/library/metadata/\(timeline.ratingKey)"),
                URLQueryItem(name: "state", value: timeline.state.rawValue),
                URLQueryItem(name: "time", value: String(timeline.time)),
            ]
            if let duration = timeline.duration {
                query.append(URLQueryItem(name: "duration", value: String(duration)))
            }
            if timeline.continuing { query.append(URLQueryItem(name: "continuing", value: "1")) }
            try await connection.send(
                "POST", "/:/timeline", query: query + [library],
                headers: ["X-Plex-Session-Identifier": timeline.session.uuidString]
            )
        case .scrobble(let key):
            try await connection.send(
                "PUT", "/:/scrobble", query: [library, URLQueryItem(name: "key", value: key)])
        case .rating(let key, let rating):
            var query = [
                library, URLQueryItem(name: "key", value: key),
                URLQueryItem(name: "rating", value: Self.format(rating)),
            ]
            if ratedAt {
                let date = String(Int(report.date.timeIntervalSince1970))
                query.append(URLQueryItem(name: "ratedAt", value: date))
            }
            try await connection.send("PUT", "/:/rate", query: query)
        }
    }

    /// Plex's rating as text: whole numbers without a decimal point, and -1 to clear.
    static func format(_ rating: Double?) -> String {
        guard let rating else { return "-1" }
        return rating == rating.rounded() ? String(Int(rating)) : String(rating)
    }

    private func log(_ message: String) {
        logSink(PlexToken.redacting(message))
    }
}

/// Where the reporter sends its updates: a server's connection, or, offline, nowhere yet (#128).
public protocol PlexRequestSending: Sendable {
    @discardableResult
    func send(
        _ method: String, _ path: String, query: [URLQueryItem], headers: [String: String]
    ) async throws -> Data
}

extension PlexRequestSending {
    @discardableResult
    func send(_ method: String, _ path: String, query: [URLQueryItem]) async throws -> Data {
        try await send(method, path, query: query, headers: [:])
    }
}

extension PlexServerConnection: PlexRequestSending {}

/// A server the app couldn't reach at launch, so it has no connection yet (#128): every update
/// waits in the outbox until the server answers and a reporter on its connection sends them.
public struct UnreachablePlexServer: PlexRequestSending {
    public init() {}

    public func send(
        _ method: String, _ path: String, query: [URLQueryItem], headers: [String: String]
    ) async throws -> Data {
        throw PlexError.serverUnreachable
    }
}
