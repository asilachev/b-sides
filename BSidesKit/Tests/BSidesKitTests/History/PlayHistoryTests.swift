import CloudKit
import Foundation
import Synchronization
import Testing

@testable import BSidesKit

/// #130: every play is recorded, saved by month, survives relaunch and updates, and syncs through
/// the user's iCloud when it's available, staying on the device when it isn't.
@MainActor
@Suite("Listening history")
struct PlayHistoryTests {
    final class Clock: Sendable {
        private let current = Mutex(Date(timeIntervalSince1970: 1_796_200_000))
        var now: Date { current.withLock { $0 } }
        func advance(_ seconds: TimeInterval) { current.withLock { $0 += seconds } }
    }

    static func track(_ item: String = "101", duration: Double? = 200) -> PlayableTrack {
        PlayableTrack(
            item: item, title: "Track \(item)", artist: "The Paper Lanterns", album: "Night Ferry",
            duration: duration, streamURL: URL(string: "https://example.invalid/\(item)")!, albumID: "A1")
    }

    @MainActor final class Events {
        var all: [PlayEvent] = []
        var records: [PlayRecord] {
            all.compactMap { if case .recorded(let record) = $0 { record } else { nil } }
        }
        var started: [NowListening] {
            all.compactMap { if case .started(let now) = $0 { now } else { nil } }
        }
    }

    /// A recorder driven by hand, its clock moved one second per progress tick.
    @MainActor struct Harness {
        let clock = Clock()
        let events = Events()
        let recorder: PlayRecorder
        var library = "server:abc"

        init(library: String = "server:abc") {
            self.library = library
            let clock = clock
            recorder = PlayRecorder(library: { library }, genre: { $0 == "A1" ? "Dream Pop" : nil }, now: { clock.now })
            let events = events
            recorder.listen { events.all.append($0) }
        }

        func play(_ entry: UUID, _ track: PlayableTrack, from start: Double = 0, to end: Double, step: Double = 1) {
            var elapsed = start
            recorder.observe(.init(entry: entry, item: track.item, track: track, status: .playing, elapsed: elapsed, duration: track.duration))
            while elapsed < end {
                clock.advance(step)
                elapsed = min(end, elapsed + step)
                recorder.observe(.init(entry: entry, item: track.item, track: track, status: .playing, elapsed: elapsed, duration: track.duration))
            }
        }

        func stop() {
            clock.advance(1)
            recorder.observe(.init(entry: nil, item: nil, track: nil, status: .stopped, elapsed: 0, duration: nil))
        }
    }

    // MARK: Recording

    @Test func aTrackHeardToTheEndIsRecordedAsFinished() {
        let harness = Harness()
        let entry = UUID()
        let track = Self.track()
        harness.play(entry, track, to: 199.5)
        harness.stop()
        #expect(harness.events.started.map(\.trackKey) == ["101"])
        let record = try! #require(harness.events.records.first)
        #expect(harness.events.records.count == 1)
        #expect(record.finished)
        #expect(record.listened == 199.5)
        #expect(record.genre == "Dream Pop")
        #expect(record.library == "server:abc")
        #expect(record.albumKey == "A1")
    }

    @Test func aTrackLeftEarlyIsASkip() {
        let harness = Harness()
        harness.play(UUID(), Self.track(), to: 40)
        harness.play(UUID(), Self.track("102"), to: 3)
        harness.stop()
        // The second one was heard for 3 seconds: under the minimum, so it leaves nothing.
        #expect(harness.events.records.map(\.trackKey) == ["101"])
        #expect(harness.events.records.first?.skipped == true)
        #expect(harness.events.records.first?.listened == 40)
    }

    @Test func seeksAndPausesDontCountAsListening() {
        let harness = Harness()
        let entry = UUID()
        let track = Self.track()
        harness.play(entry, track, to: 10)
        // Seek to 150: a jump the clock can't explain.
        harness.clock.advance(1)
        harness.recorder.observe(.init(entry: entry, item: "101", track: track, status: .playing, elapsed: 150, duration: 200))
        harness.play(entry, track, from: 150, to: 160)
        // Paused for a minute.
        harness.clock.advance(60)
        harness.recorder.observe(.init(entry: entry, item: "101", track: track, status: .paused, elapsed: 160, duration: 200))
        harness.clock.advance(60)
        harness.recorder.observe(.init(entry: entry, item: "101", track: track, status: .playing, elapsed: 160, duration: 200))
        harness.play(entry, track, from: 160, to: 185)
        harness.stop()
        let record = try! #require(harness.events.records.first)
        #expect(record.listened == 45)
        // It reached 90 % of the track, so Plex and the history agree it was played.
        #expect(record.finished)
    }

    @Test func aTrackStartsOnlyOnceItsOwnStreamPlays() {
        let harness = Harness()
        let entry = UUID()
        // The queue moved to 102 while the player still shows 101.
        harness.recorder.observe(.init(entry: entry, item: "102", track: Self.track("101"), status: .playing, elapsed: 0, duration: nil))
        #expect(harness.events.started.isEmpty)
        harness.play(entry, Self.track("102"), to: 20)
        harness.stop()
        #expect(harness.events.records.map(\.trackKey) == ["102"])
    }

    @Test func quittingRecordsThePlayInProgress() {
        let harness = Harness()
        harness.play(UUID(), Self.track(), to: 30)
        harness.recorder.finishCurrent()
        harness.stop()
        #expect(harness.events.records.count == 1)
        #expect(harness.events.records.first?.listened == 30)
    }

    // MARK: Saving

    static func temporaryFolder() -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "history-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func play(_ title: String = "Low Tide", at date: Date, library: String = "server:abc", finished: Bool = true) -> PlayRecord {
        PlayRecord(
            trackKey: title, title: title, artist: "The Paper Lanterns", album: "Night Ferry", albumKey: "A1",
            genre: "Dream Pop", library: library, startedAt: date, listened: 180, duration: 200, finished: finished)
    }

    @Test func playsSurviveARelaunchFiledByMonth() throws {
        let folder = Self.temporaryFolder()
        let december = Date(timeIntervalSince1970: 1_796_200_000)  // 2026-12-02 UTC
        let november = december.addingTimeInterval(-10 * 86_400)
        let history = PlayHistory(store: FilePlayHistoryStore(folder: folder))
        history.record(Self.play(at: december))
        history.record(Self.play("Harbour Lights", at: november))
        #expect(history.plays.map(\.title) == ["Harbour Lights", "Low Tide"])

        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path()).sorted()
        #expect(files == ["plays-2026-11.json", "plays-2026-12.json", "sync.json"])
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: folder.appending(path: "plays-2026-12.json"))) as? [String: Any]
        #expect(json?["schemaVersion"] as? Int == 1)

        let relaunched = PlayHistory(store: FilePlayHistoryStore(folder: folder))
        #expect(relaunched.plays == history.plays)
        #expect(relaunched.syncState.pending == Set(history.plays.map(\.id)))
    }

    @Test func aFileFromAnOlderBuildWithFewerFieldsStillLoads() throws {
        let folder = Self.temporaryFolder()
        let old = """
            {"schemaVersion": 1, "plays": [{"id": "5B8C3F1E-8E0A-4B3D-9C59-3A1B7E0F2D11", "trackKey": "7",
            "title": "Low Tide", "artist": "The Paper Lanterns", "album": "Night Ferry", "library": "server:abc",
            "startedAt": 1796200000, "listened": 120, "finished": false}]}
            """
        try Data(old.utf8).write(to: folder.appending(path: "plays-2026-12.json"))
        let history = PlayHistory(store: FilePlayHistoryStore(folder: folder))
        #expect(history.plays.count == 1)
        #expect(history.plays.first?.albumKey == nil)
        #expect(history.plays.first?.skipped == true)
    }

    @Test func aFileANewerBuildWroteIsLeftAlone() throws {
        let folder = Self.temporaryFolder()
        let url = folder.appending(path: "plays-2026-12.json")
        try Data(#"{"schemaVersion": 99, "plays": []}"#.utf8).write(to: url)
        let history = PlayHistory(store: FilePlayHistoryStore(folder: folder))
        #expect(history.plays.isEmpty)
        // Kept as it is, even after a play is recorded, so that newer build still reads it.
        history.record(Self.play(at: Date(timeIntervalSince1970: 1_796_200_000)))
        #expect(try String(contentsOf: url, encoding: .utf8).contains("99"))
    }

    @Test func demoPlaysNeverWaitForICloud() {
        let history = PlayHistory(store: MemoryPlayHistoryStore())
        history.record(Self.play(at: .now, library: PlayRecord.demoLibrary))
        history.record(Self.play(at: .now))
        #expect(history.pendingPlays.map(\.library) == ["server:abc"])
    }

    @Test func theSamePlayFromTwoPlacesIsKeptOnce() {
        let history = PlayHistory(store: MemoryPlayHistoryStore())
        let play = Self.play(at: .now)
        history.record(play)
        history.merge([play, play])
        #expect(history.plays.count == 1)
    }

    // MARK: iCloud

    actor FakeCloud: PlayHistoryCloud {
        var available: Bool
        var failPush = false
        var remote: [PlayRecord] = []
        var pushes: [[PlayRecord]] = []
        var fetchedSince: [Data?] = []

        init(available: Bool, remote: [PlayRecord] = []) {
            self.available = available
            self.remote = remote
        }

        func setFailPush(_ fail: Bool) { failPush = fail }

        func isAvailable() async -> Bool { available }

        func push(_ plays: [PlayRecord]) async throws {
            if failPush { throw URLError(.notConnectedToInternet) }
            pushes.append(plays)
        }

        func fetch(since token: Data?) async throws -> PlayHistoryChanges {
            fetchedSince.append(token)
            // Two pages: the first half, then the rest.
            if token == nil {
                return PlayHistoryChanges(plays: Array(remote.prefix(remote.count / 2)), token: Data("1".utf8), moreComing: true)
            }
            if token == Data("1".utf8) {
                return PlayHistoryChanges(plays: Array(remote.dropFirst(remote.count / 2)), token: Data("2".utf8), moreComing: false)
            }
            return PlayHistoryChanges(plays: [], token: token, moreComing: false)
        }
    }

    @Test func withoutICloudTheHistoryStaysOnTheDevice() async {
        let history = PlayHistory(store: MemoryPlayHistoryStore())
        history.record(Self.play(at: .now))
        let cloud = FakeCloud(available: false)
        let sync = PlayHistorySync(history: history, cloud: cloud, log: { _ in })
        sync.sync()
        await sync.idle()
        #expect(await cloud.pushes.isEmpty)
        #expect(history.pendingPlays.count == 1)
    }

    @Test func iCloudBringsOtherDevicesPlaysAndTakesThisOnes() async {
        let history = PlayHistory(store: MemoryPlayHistoryStore())
        let base = Date(timeIntervalSince1970: 1_796_200_000)
        for index in 0..<450 { history.record(Self.play("T\(index)", at: base.addingTimeInterval(Double(index) * 300))) }
        history.record(Self.play(at: base, library: PlayRecord.demoLibrary))
        let remote = (0..<5).map { Self.play("Remote \($0)", at: base.addingTimeInterval(-Double($0) * 86_400)) }
        let cloud = FakeCloud(available: true, remote: remote + [Self.play(at: base, library: PlayRecord.demoLibrary)])
        let sync = PlayHistorySync(history: history, cloud: cloud, log: { _ in })
        sync.sync()
        await sync.idle()

        #expect(await cloud.pushes.map(\.count) == [200, 200, 50])
        #expect(await cloud.pushes.joined().allSatisfy { !$0.isDemo })
        #expect(history.pendingPlays.isEmpty)
        #expect(history.plays.count == 451 + 5)
        #expect(history.syncState.changeToken == Data("2".utf8))

        // The next sync asks only for what changed since.
        sync.sync()
        await sync.idle()
        #expect(await cloud.fetchedSince.last == Data("2".utf8))
    }

    @Test func aFailedSendWaitsForTheNextSync() async {
        let history = PlayHistory(store: MemoryPlayHistoryStore())
        history.record(Self.play(at: .now))
        let cloud = FakeCloud(available: true)
        await cloud.setFailPush(true)
        let sync = PlayHistorySync(history: history, cloud: cloud, log: { _ in })
        sync.sync()
        await sync.idle()
        #expect(history.pendingPlays.count == 1)
        await cloud.setFailPush(false)
        sync.sync()
        await sync.idle()
        #expect(history.pendingPlays.isEmpty)
    }

    @Test func aPlayRoundTripsThroughAnICloudRecord() {
        let play = Self.play(at: Date(timeIntervalSince1970: 1_796_200_000), finished: false)
        let record = CloudKitPlayHistory.record(play)
        #expect(record.recordID.recordName == play.id.uuidString)
        #expect(record.recordID.zoneID.zoneName == "History")
        #expect(CloudKitPlayHistory.play(from: record) == play)
    }

    @Test func iCloudIsOffUntilTheBuildNamesItsContainer() {
        // The test bundle's Info.plist names no container, like every build before the owner
        // turns iCloud on: no `CKContainer` is made, so nothing can crash for want of it.
        #expect(CloudKitPlayHistory.fromBundle(Bundle(for: Events.self)) == nil)
    }
}
