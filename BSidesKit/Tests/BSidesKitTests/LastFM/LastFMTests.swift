import Foundation
import Synchronization
import Testing

@testable import BSidesKit

/// #129: B-Sides connects to Last.fm through its web authentication, signs every call, scrobbles
/// by Last.fm's rules, and keeps what Last.fm couldn't take until it answers again. A fake Last.fm
/// answers every request; nothing reaches the network.
@MainActor
@Suite("Last.fm")
struct LastFMTests {
    static let config = LastFMConfig(apiKey: "demo-key", secret: "demo-secret")
    static let session = LastFMSession(username: "paperlanterns", key: LastFMSessionKey("demo-session-key"))

    /// A fake Last.fm: records each request's parameters and answers from a script.
    final class FakeLastFM: HTTPTransport {
        struct Request: Sendable {
            var method: String
            var http: String
            var parameters: [String: String]
        }

        enum Answer: Sendable {
            case json(String)
            case offline
        }

        let requests = Mutex<[Request]>([])
        let answers = Mutex<[String: Answer]>([:])

        func answer(_ method: String, _ answer: Answer) { answers.withLock { $0[method] = answer } }
        var sent: [Request] { requests.withLock { $0 } }
        func sent(_ method: String) -> [Request] { sent.filter { $0.method == method } }

        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            let query: String
            if request.httpMethod == "POST" {
                query = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
            } else {
                query = request.url?.query(percentEncoded: true) ?? ""
            }
            var parameters: [String: String] = [:]
            for pair in query.split(separator: "&") {
                let parts = pair.split(separator: "=", maxSplits: 1).map(String.init)
                let name = parts[0].removingPercentEncoding ?? parts[0]
                parameters[name] = parts.count > 1 ? parts[1].removingPercentEncoding ?? parts[1] : ""
            }
            let method = parameters["method"] ?? ""
            requests.withLock { $0.append(Request(method: method, http: request.httpMethod ?? "GET", parameters: parameters)) }
            let answer = answers.withLock { $0[method] } ?? .json("{}")
            switch answer {
            case .offline:
                throw URLError(.notConnectedToInternet)
            case .json(let body):
                let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (Data(body.utf8), response)
            }
        }
    }

    static func play(
        _ title: String = "Low Tide", duration: Double? = 200, listened: Double = 120, library: String = "server:abc",
        at seconds: Double = 1_796_200_000
    ) -> PlayRecord {
        PlayRecord(
            trackKey: title, title: title, artist: "The Paper Lanterns", album: "Night Ferry", library: library,
            startedAt: Date(timeIntervalSince1970: seconds), listened: listened, duration: duration,
            finished: listened >= (duration ?? 0) * 0.9)
    }

    // MARK: Signing and the session

    @Test func signaturesFollowLastFMsSpec() {
        // The parameters sorted and joined, the secret appended, `format` left out, then MD5:
        // md5("api_keyxxxxmethodauth.getSessiontokenyyyyilovecher").
        let signature = LastFMClient.signature(
            ["api_key": "xxxx", "method": "auth.getSession", "token": "yyyy", "format": "json"], secret: "ilovecher")
        #expect(signature == "823df9939bce8abaf766d357c0eb08e1")
    }

    @Test func connectingTradesAnAuthorisedTokenForASession() async throws {
        let lastFM = FakeLastFM()
        lastFM.answer("auth.getToken", .json(#"{"token":"tok123"}"#))
        lastFM.answer("auth.getSession", .json(#"{"session":{"name":"paperlanterns","key":"sk-1","subscriber":0}}"#))
        let client = LastFMClient(config: Self.config, transport: lastFM)
        let token = try await client.token()
        let url = client.authorisationURL(token: token)
        #expect(url.absoluteString == "https://www.last.fm/api/auth/?api_key=demo-key&token=tok123&cb=bsides://lastfm")
        let session = try await client.session(token: token)
        #expect(session.username == "paperlanterns")
        #expect(session.key.value == "sk-1")
        // The key prints redacted.
        #expect(!"\(session)".contains("sk-1"))
        let request = try #require(lastFM.sent("auth.getSession").first)
        #expect(request.parameters["token"] == "tok123")
        #expect(request.parameters["api_sig"] == LastFMClient.signature(
            ["api_key": "demo-key", "method": "auth.getSession", "token": "tok123"], secret: "demo-secret"))
    }

    @Test func lastFMsErrorsComeBackAsErrors() async {
        let lastFM = FakeLastFM()
        lastFM.answer("auth.getSession", .json(#"{"error":14,"message":"This token has not been authorized"}"#))
        let client = LastFMClient(config: Self.config, transport: lastFM)
        await #expect(throws: LastFMError.api(code: 14, message: "This token has not been authorized")) {
            try await client.session(token: "t")
        }
    }

    @Test func theFeatureIsHiddenWithoutAKey() {
        #expect(LastFMConfig.from(info: [:]) == nil)
        #expect(LastFMConfig.from(info: ["LastFMAPIKey": "", "LastFMAPISecret": ""]) == nil)
        #expect(LastFMConfig.from(info: ["LastFMAPIKey": "$(LASTFM_API_KEY)", "LastFMAPISecret": "s"]) == nil)
        #expect(LastFMConfig.from(info: ["LastFMAPIKey": "k", "LastFMAPISecret": "s"]) == LastFMConfig(apiKey: "k", secret: "s"))
    }

    @Test func theSessionIsSavedOnlyTheUserCanReadIt() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "lastfm-\(UUID().uuidString)")
        let store = FileLastFMSessionStore(file: folder.appending(path: "lastfm.json"))
        #expect(try store.load() == nil)
        try store.save(Self.session)
        #expect(try store.load() == Self.session)
        let attributes = try FileManager.default.attributesOfItem(atPath: store.file.path())
        #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        try store.remove()
        #expect(try store.load() == nil)
    }

    // MARK: Scrobbling rules

    @Test func scrobblesFollowLastFMsRules() {
        // Half of a 200-second track.
        #expect(LastFMScrobbler.counts(Self.play(duration: 200, listened: 100)))
        #expect(!LastFMScrobbler.counts(Self.play(duration: 200, listened: 99)))
        // Four minutes of a long track is enough.
        #expect(LastFMScrobbler.counts(Self.play(duration: 1_200, listened: 240)))
        #expect(!LastFMScrobbler.counts(Self.play(duration: 1_200, listened: 239)))
        // 30 seconds or shorter never scrobbles.
        #expect(!LastFMScrobbler.counts(Self.play(duration: 30, listened: 30)))
        // Without a length, only four minutes heard counts.
        #expect(!LastFMScrobbler.counts(Self.play(duration: nil, listened: 200)))
        #expect(LastFMScrobbler.counts(Self.play(duration: nil, listened: 240)))
        // The demo's plays are made up.
        #expect(!LastFMScrobbler.counts(Self.play(listened: 200, library: PlayRecord.demoLibrary)))
    }

    @Test func aPlayIsScrobbledWithItsStartTime() async throws {
        let lastFM = FakeLastFM()
        let scrobbler = LastFMScrobbler(
            client: LastFMClient(config: Self.config, transport: lastFM), session: Self.session,
            store: InMemoryLastFMOutboxStore(), log: { _ in })
        scrobbler.handle(.recorded(Self.play(listened: 150)))
        scrobbler.handle(.recorded(Self.play("Skipped", listened: 20)))
        await scrobbler.idle()
        let request = try #require(lastFM.sent("track.scrobble").first)
        #expect(lastFM.sent("track.scrobble").count == 1)
        #expect(request.http == "POST")
        #expect(request.parameters["artist[0]"] == "The Paper Lanterns")
        #expect(request.parameters["track[0]"] == "Low Tide")
        #expect(request.parameters["album[0]"] == "Night Ferry")
        #expect(request.parameters["timestamp[0]"] == "1796200000")
        #expect(request.parameters["duration[0]"] == "200")
        #expect(request.parameters["sk"] == "demo-session-key")
        #expect(request.parameters["track[1]"] == nil)
        #expect(scrobbler.outbox.isEmpty)
    }

    @Test func nowPlayingIsSentWhenATrackStarts() async throws {
        let lastFM = FakeLastFM()
        let scrobbler = LastFMScrobbler(
            client: LastFMClient(config: Self.config, transport: lastFM), session: Self.session, store: nil, log: { _ in })
        scrobbler.handle(.started(NowListening(
            trackKey: "7", title: "Low Tide", artist: "The Paper Lanterns", album: "Night Ferry", albumKey: nil,
            duration: 200.4, library: "server:abc", startedAt: .now)))
        scrobbler.handle(.started(NowListening(
            trackKey: "8", title: "Made Up", artist: "Demo", album: "Demo", albumKey: nil,
            duration: 200, library: PlayRecord.demoLibrary, startedAt: .now)))
        for _ in 0..<50 where lastFM.sent("track.updateNowPlaying").isEmpty { await Task.yield() }
        try await Task.sleep(for: .milliseconds(50))
        let sent = lastFM.sent("track.updateNowPlaying")
        #expect(sent.count == 1)
        #expect(sent.first?.parameters["track"] == "Low Tide")
        #expect(sent.first?.parameters["duration"] == "200")
    }

    @Test func offlineScrobblesWaitAndGoInBatchesOfFifty() async throws {
        let lastFM = FakeLastFM()
        lastFM.answer("track.scrobble", .offline)
        let store = InMemoryLastFMOutboxStore()
        let scrobbler = LastFMScrobbler(
            client: LastFMClient(config: Self.config, transport: lastFM), session: Self.session, store: store, log: { _ in })
        for index in 0..<120 {
            scrobbler.handle(.recorded(Self.play("T\(index)", listened: 150, at: 1_796_200_000 + Double(index) * 200)))
            await scrobbler.idle()
        }
        #expect(scrobbler.outbox.count == 120)
        #expect(try store.load().count == 120)

        // A relaunch finds them saved and sends them once Last.fm answers.
        lastFM.answer("track.scrobble", .json(#"{"scrobbles":{"@attr":{"accepted":50,"ignored":0}}}"#))
        let relaunched = LastFMScrobbler(
            client: LastFMClient(config: Self.config, transport: lastFM), session: Self.session, store: store, log: { _ in })
        await relaunched.idle()
        // The failed tries were recorded too; the last three are the ones that went through.
        let sizes = lastFM.sent("track.scrobble").suffix(3).map { request in request.parameters.keys.filter { $0.hasPrefix("track[") }.count }
        #expect(sizes == [50, 50, 20])
        #expect(relaunched.outbox.isEmpty)
        #expect(try store.load().isEmpty)
    }

    @Test func aRevokedSessionStopsSendingAndKeepsWhatWaits() async {
        let lastFM = FakeLastFM()
        lastFM.answer("track.scrobble", .json(#"{"error":9,"message":"Invalid session key"}"#))
        let scrobbler = LastFMScrobbler(
            client: LastFMClient(config: Self.config, transport: lastFM), session: Self.session,
            store: InMemoryLastFMOutboxStore(), log: { _ in })
        scrobbler.handle(.recorded(Self.play(listened: 150)))
        await scrobbler.idle()
        #expect(scrobbler.needsReconnect)
        #expect(scrobbler.outbox.count == 1)
    }

    @Test func aScrobbleLastFMRefusesForGoodIsDropped() async {
        let lastFM = FakeLastFM()
        lastFM.answer("track.scrobble", .json(#"{"error":6,"message":"Invalid parameters"}"#))
        let scrobbler = LastFMScrobbler(
            client: LastFMClient(config: Self.config, transport: lastFM), session: Self.session,
            store: InMemoryLastFMOutboxStore(), log: { _ in })
        scrobbler.handle(.recorded(Self.play(listened: 150)))
        await scrobbler.idle()
        #expect(scrobbler.outbox.isEmpty)
        #expect(!scrobbler.needsReconnect)
    }

    @Test func lovesFollowTheLatestRating() async {
        let lastFM = FakeLastFM()
        lastFM.answer("track.love", .offline)
        lastFM.answer("track.unlove", .offline)
        let scrobbler = LastFMScrobbler(
            client: LastFMClient(config: Self.config, transport: lastFM), session: Self.session,
            store: InMemoryLastFMOutboxStore(), log: { _ in })
        scrobbler.love(artist: "The Paper Lanterns", track: "Low Tide", loved: true)
        await scrobbler.idle()
        scrobbler.love(artist: "The Paper Lanterns", track: "Low Tide", loved: false)
        await scrobbler.idle()
        #expect(scrobbler.outbox == [.love(artist: "The Paper Lanterns", track: "Low Tide", loved: false)])
        lastFM.answer("track.unlove", .json("{}"))
        lastFM.answer("track.love", .json("{}"))
        scrobbler.flush()
        await scrobbler.idle()
        #expect(lastFM.sent("track.unlove").count == 2)  // one failed try, then the send
        #expect(scrobbler.outbox.isEmpty)
    }

    @Test func theOutboxFileIsVersioned() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "lastfm-outbox-\(UUID().uuidString).json")
        let store = FileLastFMOutboxStore(url: url)
        let item = LastFMPending.scrobble(LastFMScrobble(artist: "A", track: "T", album: nil, timestamp: 1, duration: 200))
        try store.save([item])
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        #expect(json?["schemaVersion"] as? Int == 1)
        #expect(try store.load() == [item])
    }
}
