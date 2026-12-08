import Foundation
import Synchronization
import Testing

@testable import BSidesKit

/// docs/plan.md → #11: B-Sides tells the server what plays, marks tracks played, writes ratings,
/// and keeps what the server couldn't take until it answers again. A fake network stands in for
/// the server, a fake clock for time.
@MainActor
@Suite("Reporting to Plex")
struct PlexReporterTests {
    // MARK: Fakes

    final class MemoryOutbox: PlexOutboxStore {
        let reports = Mutex<[PlexReport]>([])
        func load() throws -> [PlexReport] { reports.withLock { $0 } }
        func save(_ reports: [PlexReport]) throws { self.reports.withLock { $0 = reports } }
        var current: [PlexReport] { reports.withLock { $0 } }
    }

    /// A clock that moves only when told, by fractions of a second too.
    final class ManualClock: Sendable {
        private let current = Mutex(Date(timeIntervalSinceReferenceDate: 800_000_000))
        var now: Date { current.withLock { $0 } }
        func advance(_ seconds: TimeInterval) { current.withLock { $0 += seconds } }
    }

    final class LogRecorder: Sendable {
        let lines = Mutex<[String]>([])
        var sink: @Sendable (String) -> Void { { line in self.lines.withLock { $0.append(line) } } }
    }

    /// One request the server got: its method, path, query and session.
    struct Sent: Equatable {
        var method: String
        var path: String
        var query: [String: String]
        var session: String?
        var token: String?

        init(_ request: URLRequest) {
            let components = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!
            method = request.httpMethod ?? "GET"
            path = components.path
            query = Dictionary(
                (components.queryItems ?? []).map { ($0.name, $0.value ?? "") },
                uniquingKeysWith: { _, last in last })
            session = request.value(forHTTPHeaderField: "X-Plex-Session-Identifier")
            token = request.value(forHTTPHeaderField: "X-Plex-Token")
        }
    }

    static let reportPaths = ["/:/timeline", "/:/scrobble", "/:/rate"]

    /// Makes every connection of the demo server answer, reports included.
    static func online(_ network: FakePlexNetwork, scrobble: FakePlexNetwork.Answer? = nil) {
        for base in [DemoServer.local, DemoServer.remote, DemoServer.relay] {
            network.route(base + "/identity", .json(200, DemoServer.identity))
            network.route(base + "/:/timeline", .json(200, "{}"))
            network.route(base + "/:/scrobble", scrobble ?? .json(200, "{}"))
            network.route(base + "/:/rate", .json(200, "{}"))
        }
    }

    /// Makes every connection stop answering.
    static func offline(_ network: FakePlexNetwork) {
        for base in [DemoServer.local, DemoServer.remote, DemoServer.relay] {
            for path in ["/identity"] + reportPaths { network.route(base + path, .offline) }
        }
    }

    /// The reports the server got, in order, without the probes.
    static func reports(_ network: FakePlexNetwork) -> [Sent] {
        network.requests.map(Sent.init).filter { reportPaths.contains($0.path) }
    }

    let network = FakePlexNetwork()
    let clock = ManualClock()
    let store = MemoryOutbox()
    let log = LogRecorder()

    private func makeReporter(store: (any PlexOutboxStore)? = nil) -> PlexReporter {
        let clock = clock
        return PlexReporter(
            connection: DemoServer.connection(on: network), store: store ?? self.store,
            now: { clock.now }, log: log.sink
        )
    }

    /// The player's state for one entry, its own track loaded unless `track` says otherwise.
    private func snapshot(
        _ entry: UUID?, _ item: String?, _ status: Player.Status, at elapsed: Double = 0,
        duration: Double? = 200, track: String? = nil
    ) -> PlexReporter.Snapshot {
        PlexReporter.Snapshot(
            entry: entry, item: item, trackItem: track ?? item, status: status, elapsed: elapsed,
            duration: duration
        )
    }

    /// Plays `entry` from `start` for `seconds`, with the engine's ticks every half second, and
    /// lets the reporter send between them.
    private func play(
        _ reporter: PlexReporter, _ entry: UUID, _ item: String, from start: Double,
        for seconds: Double
    ) async {
        var elapsed = start
        while elapsed < start + seconds {
            clock.advance(0.5)
            elapsed += 0.5
            reporter.observe(snapshot(entry, item, .playing, at: elapsed))
            await reporter.idle()
        }
    }

    /// Lets the reporter send what it has, as the time between real snapshots does.
    private func wait(_ reporter: PlexReporter) async {
        await reporter.idle()
    }

    // MARK: Timeline

    @Test("Playing a track sends a timeline with its keys, the state, and times in milliseconds")
    func timelineParameters() async {
        Self.online(network)
        let reporter = makeReporter()
        reporter.observe(snapshot(UUID(), "a1", .playing, at: 12.3456, duration: 201.5))
        await wait(reporter)

        let sent = Self.reports(network)
        #expect(sent.count == 1)
        #expect(sent.first?.method == "POST")
        #expect(sent.first?.path == "/:/timeline")
        #expect(
            sent.first?.query == [
                "ratingKey": "a1", "key": "/library/metadata/a1", "state": "playing",
                "time": "12346", "duration": "201500",
                "identifier": "com.plexapp.plugins.library",
            ])
        #expect(sent.first?.session?.isEmpty == false)
        // The key's slashes are encoded, as Plex's own clients send it.
        let query = network.requests.last?.url?.query()
        #expect(query?.contains("key=%2Flibrary%2Fmetadata%2Fa1") == true)
    }

    @Test("While playing, a timeline goes every 10 seconds and not on the ticks in between")
    func timelineEveryTenSeconds() async {
        Self.online(network)
        let reporter = makeReporter()
        let entry = UUID()
        reporter.observe(snapshot(entry, "a1", .playing))
        await play(reporter, entry, "a1", from: 0, for: 9.5)
        await wait(reporter)
        #expect(Self.reports(network).count == 1)

        await play(reporter, entry, "a1", from: 9.5, for: 25)
        await wait(reporter)
        let times = Self.reports(network).map { $0.query["time"] }
        #expect(times == ["0", "10000", "20000", "30000"])
        // One session for the whole play of the track.
        #expect(Set(Self.reports(network).map(\.session)).count == 1)
    }

    @Test("Pausing, resuming and seeking each send a timeline at once")
    func timelineOnStateChange() async {
        Self.online(network)
        let reporter = makeReporter()
        let entry = UUID()
        reporter.observe(snapshot(entry, "a1", .playing, at: 0))
        await play(reporter, entry, "a1", from: 0, for: 3)
        await wait(reporter)
        reporter.observe(snapshot(entry, "a1", .paused, at: 3))
        await wait(reporter)
        clock.advance(60)
        reporter.observe(snapshot(entry, "a1", .playing, at: 3))
        await wait(reporter)
        clock.advance(0.5)
        reporter.observe(snapshot(entry, "a1", .playing, at: 120))
        await wait(reporter)

        let sent = Self.reports(network).map { "\($0.query["state"]!) \($0.query["time"]!)" }
        #expect(sent == ["playing 0", "paused 3000", "playing 3000", "playing 120000"])
    }

    @Test("A queue restored paused isn't reported until it plays")
    func restoredQueueWaitsForPlay() async {
        Self.online(network)
        let reporter = makeReporter()
        let entry = UUID()
        reporter.observe(snapshot(entry, "a1", .loading, at: 42))
        reporter.observe(snapshot(entry, "a1", .paused, at: 42))
        await wait(reporter)
        #expect(Self.reports(network).isEmpty)

        reporter.observe(snapshot(entry, "a1", .playing, at: 42))
        await wait(reporter)
        #expect(Self.reports(network).map { $0.query["state"] } == ["playing"])
    }

    // MARK: Played

    @Test("A track that ends is reported stopped, continuing, and marked played")
    func scrobbleAtTheEnd() async {
        Self.online(network)
        let reporter = makeReporter()
        let first = UUID()
        reporter.observe(snapshot(first, "a1", .playing, at: 199))
        await wait(reporter)
        await play(reporter, first, "a1", from: 199, for: 0.5)
        // Gapless: the next entry and its track arrive together.
        reporter.observe(snapshot(UUID(), "a2", .playing, at: 0))
        await wait(reporter)

        let sent = Self.reports(network)
        #expect(sent.map(\.path) == ["/:/timeline", "/:/timeline", "/:/scrobble", "/:/timeline"])
        #expect(sent[1].query["state"] == "stopped")
        #expect(sent[1].query["time"] == "199500")
        #expect(sent[1].query["continuing"] == "1")
        #expect(sent[2].method == "PUT")
        #expect(sent[2].query == ["identifier": "com.plexapp.plugins.library", "key": "a1"])
        #expect(sent[3].query["ratingKey"] == "a2")
        #expect(sent[3].session != sent[0].session)
    }

    @Test("A track that plays again with repeat one is marked played and starts a new play")
    func repeatOneCountsEachPlay() async {
        Self.online(network)
        let reporter = makeReporter()
        let entry = UUID()
        var first = snapshot(entry, "a1", .playing, at: 199)
        first.start = 1
        reporter.observe(first)
        await wait(reporter)
        // The same queue entry again, from the top: `Player.trackStarts` moved on (#77).
        var again = snapshot(entry, "a1", .playing, at: 0)
        again.start = 2
        reporter.observe(again)
        await wait(reporter)

        let sent = Self.reports(network)
        #expect(sent.map(\.path) == ["/:/timeline", "/:/timeline", "/:/scrobble", "/:/timeline"])
        #expect(sent[1].query["state"] == "stopped")
        #expect(sent[3].query["ratingKey"] == "a1")
        #expect(sent[3].session != sent[0].session)
    }

    @Test("A track skipped from 90 % on counts as played; before that it doesn't")
    func scrobbleThreshold() async {
        Self.online(network)
        let reporter = makeReporter()
        let early = UUID()
        reporter.observe(snapshot(early, "a1", .playing, at: 179))
        // "Next" while the next track loads: the old track still shows, at 0.
        let late = UUID()
        reporter.observe(snapshot(late, "a2", .loading, at: 0, track: "a1"))
        reporter.observe(snapshot(late, "a2", .playing, at: 180))
        reporter.observe(snapshot(UUID(), "a3", .loading, at: 0, track: "a2"))
        await wait(reporter)

        let scrobbled = Self.reports(network).filter { $0.path == "/:/scrobble" }
        #expect(scrobbled.map { $0.query["key"] } == ["a2"])
    }

    @Test("The end of the queue stops the session without continuing")
    func endOfQueue() async {
        Self.online(network)
        let reporter = makeReporter()
        let entry = UUID()
        reporter.observe(snapshot(entry, "a1", .playing, at: 199.5))
        reporter.observe(snapshot(nil, nil, .stopped, duration: nil))
        await wait(reporter)

        let last = Self.reports(network).last { $0.path == "/:/timeline" }
        #expect(last?.query["state"] == "stopped")
        #expect(last?.query["continuing"] == nil)
        #expect(Self.reports(network).contains { $0.path == "/:/scrobble" })
    }

    // MARK: Ratings

    @Test("Stars from 0 to 5 become Plex's 0 to 10, and no stars clears the rating with -1")
    func ratingMapping() async {
        #expect(PlexReporter.plexRating(stars: 3.5) == 7)
        #expect(PlexReporter.plexRating(stars: 5) == 10)
        #expect(PlexReporter.plexRating(stars: 0) == 0)
        #expect(PlexReporter.plexRating(stars: 9) == 10)
        #expect(PlexReporter.plexRating(stars: nil) == nil)
        #expect(PlexReporter.format(nil) == "-1")
        #expect(PlexReporter.format(7) == "7")

        Self.online(network)
        let reporter = makeReporter()
        reporter.rate(ratingKey: "album-7", stars: 3.5)
        reporter.rate(ratingKey: "a1", stars: 5)
        reporter.rate(ratingKey: "a2", stars: nil)
        await wait(reporter)

        let sent = Self.reports(network)
        #expect(sent.map(\.method) == ["PUT", "PUT", "PUT"])
        #expect(sent.map(\.path) == ["/:/rate", "/:/rate", "/:/rate"])
        #expect(
            sent.map(\.query) == [
                ["identifier": "com.plexapp.plugins.library", "key": "album-7", "rating": "7"],
                ["identifier": "com.plexapp.plugins.library", "key": "a1", "rating": "10"],
                ["identifier": "com.plexapp.plugins.library", "key": "a2", "rating": "-1"],
            ])
    }

    // MARK: Offline

    @Test("Offline, scrobbles and ratings wait in the saved outbox, oldest first after a relaunch")
    func outboxSurvivesRelaunch() async {
        Self.offline(network)
        let reporter = makeReporter()
        let entry = UUID()
        reporter.observe(snapshot(entry, "a1", .playing, at: 195))
        reporter.observe(snapshot(nil, nil, .stopped, duration: nil))
        reporter.rate(ratingKey: "album-7", stars: 4)
        reporter.rate(ratingKey: "a1", stars: 2)
        await wait(reporter)

        let waiting = store.current.map(\.kind)
        #expect(waiting.count == 4)

        // The next launch, with the server back.
        Self.online(network)
        let before = Self.reports(network).count
        let relaunched = makeReporter()
        await wait(relaunched)

        let sent = Self.reports(network).dropFirst(before)
        #expect(sent.map(\.path) == ["/:/timeline", "/:/scrobble", "/:/rate", "/:/rate"])
        #expect(sent.first?.query["state"] == "stopped")
        #expect(sent.first?.query["time"] == "195000")
        #expect(sent.map { $0.query["key"] }.dropFirst() == ["a1", "album-7", "a1"])
        #expect(store.current.isEmpty)
    }

    @Test("Offline, stale timelines are dropped: only the latest position waits, as stopped")
    func staleTimelinesDropped() async {
        Self.offline(network)
        let reporter = makeReporter()
        let entry = UUID()
        reporter.observe(snapshot(entry, "a1", .playing))
        await play(reporter, entry, "a1", from: 0, for: 30)
        await wait(reporter)

        let timelines = reporter.outbox.compactMap { report -> PlexTimeline? in
            if case .timeline(let timeline) = report.kind { timeline } else { nil }
        }
        #expect(timelines.count == 1)
        #expect(timelines.first?.state == .stopped)
        #expect(timelines.first?.time == 30000)

        // Back online while the track still plays: one update, where it is now, still playing.
        Self.online(network)
        let before = Self.reports(network).count
        reporter.flush()
        await wait(reporter)
        let sent = Self.reports(network).dropFirst(before)
        #expect(sent.map { $0.query["state"] } == ["playing"])
        #expect(sent.first?.query["time"] == "30000")
        #expect(reporter.outbox.isEmpty)
    }

    @Test("A newer rating for the same item replaces one still waiting")
    func newerRatingReplaces() async {
        Self.offline(network)
        let reporter = makeReporter()
        reporter.rate(ratingKey: "a1", stars: 1)
        await wait(reporter)
        reporter.rate(ratingKey: "a1", stars: 4)
        await wait(reporter)
        #expect(store.current.map(\.kind) == [.rating(ratingKey: "a1", rating: 8)])
    }

    @Test("A rating that waited carries the time it was made")
    func waitedRatingKeepsItsDate() async {
        Self.offline(network)
        let reporter = makeReporter()
        let madeAt = clock.now
        reporter.rate(ratingKey: "a1", stars: 3)
        await wait(reporter)

        clock.advance(3600)
        Self.online(network)
        reporter.flush()
        await wait(reporter)
        let rate = Self.reports(network).last { $0.path == "/:/rate" }
        #expect(rate?.query["ratedAt"] == String(Int(madeAt.timeIntervalSince1970)))
    }

    @Test("An update the server refuses for good, such as a deleted track's, is dropped and logged")
    func refusedUpdateIsDropped() async {
        Self.online(network, scrobble: .json(404, "{}"))
        let reporter = makeReporter()
        reporter.observe(snapshot(UUID(), "gone", .playing, at: 199))
        reporter.observe(snapshot(nil, nil, .stopped, duration: nil))
        await wait(reporter)
        #expect(reporter.outbox.isEmpty)
        #expect(log.lines.withLock { $0 }.contains { $0.contains("dropped") })
    }

    @Test("The outbox file keeps reports across launches, and an unreadable file is kept aside")
    func outboxFile() throws {
        let folder = FileManager.default.temporaryDirectory
            .appending(path: "bsides-outbox-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = FilePlexOutboxStore(url: folder.appending(path: "plex-outbox-demo.json"))
        #expect(try file.load().isEmpty)

        let reports = [
            PlexReport(.scrobble(ratingKey: "a1"), date: clock.now),
            PlexReport(.rating(ratingKey: "a2", rating: nil), date: clock.now),
            PlexReport(
                .timeline(
                    PlexTimeline(
                        ratingKey: "a3", state: .stopped, time: 1000, duration: nil,
                        session: UUID())),
                date: clock.now),
        ]
        try file.save(reports)
        #expect(try FilePlexOutboxStore(url: file.url).load() == reports)

        try Data("not json".utf8).write(to: file.url)
        #expect(throws: (any Error).self) { try file.load() }
        let kept = try FileManager.default.contentsOfDirectory(atPath: folder.path())
        #expect(kept.contains { $0.contains("unreadable") })
    }

    // MARK: The token

    @Test("The token goes only in a header: never in a URL, the outbox or the log")
    func tokenNeverInURLs() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appending(path: "bsides-outbox-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = FilePlexOutboxStore(url: folder.appending(path: "plex-outbox-demo.json"))

        Self.offline(network)
        let reporter = makeReporter(store: file)
        reporter.observe(snapshot(UUID(), "a1", .playing, at: 199))
        reporter.observe(snapshot(nil, nil, .stopped, duration: nil))
        reporter.rate(ratingKey: "a1", stars: 2)
        await wait(reporter)
        let saved = try String(contentsOf: file.url, encoding: .utf8)
        #expect(!saved.contains(DemoServer.serverToken))

        Self.online(network, scrobble: .json(404, "{}"))
        reporter.flush()
        await wait(reporter)

        let reports = network.requests.filter { Self.reportPaths.contains($0.url!.path()) }
        #expect(!reports.isEmpty)
        for request in network.requests {
            #expect(!request.url!.absoluteString.contains(DemoServer.serverToken))
            #expect(request.value(forHTTPHeaderField: "X-Plex-Token") == DemoServer.serverToken)
        }
        for line in log.lines.withLock({ $0 }) {
            #expect(!line.contains(DemoServer.serverToken))
        }
        let errors: [PlexError] = [
            .notFound("/:/scrobble"), .serverUnreachable, .unexpectedStatus(400),
        ]
        for error in errors {
            #expect(!"\(error)".contains(DemoServer.serverToken))
        }
    }

    // MARK: With the real player

    @Test("The reporter follows the player: playing an album reports its first track")
    func followsThePlayer() async throws {
        Self.online(network)
        let engine = PlayerTests.FakeEngine()
        let player = Player(engine: engine, source: PlayerTests.FakeSource(), log: log.sink)
        let clock = clock
        let reporter = PlexReporter(
            player: player, connection: DemoServer.connection(on: network), store: store,
            now: { clock.now }, log: log.sink
        )
        await player.play(["a1", "a2"])

        // The observation arrives on a later turn of the main actor.
        for _ in 0..<200 where Self.reports(network).isEmpty {
            try await Task.sleep(for: .milliseconds(10))
            await reporter.idle()
        }
        let first = Self.reports(network).first
        #expect(first?.query["ratingKey"] == "a1")
        #expect(first?.query["state"] == "playing")
        #expect(first?.query["duration"] == "200000")
    }
}
