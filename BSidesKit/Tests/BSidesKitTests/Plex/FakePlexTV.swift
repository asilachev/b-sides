import Foundation

@testable import BSidesKit

/// A stand-in for plex.tv: answers each request from a script and records what it was sent, so
/// the tests never touch the network (#5).
final class FakePlexTV: HTTPTransport, @unchecked Sendable {
    /// One scripted answer: a status and a JSON body, or a dropped connection.
    enum Answer {
        case json(Int, String)
        case offline
    }

    // @unchecked: every access to the two arrays goes through `lock`.
    private let lock = NSLock()
    private var answers: [Answer]
    private var sent: [URLRequest] = []

    init(_ answers: [Answer]) {
        self.answers = answers
    }

    var requests: [URLRequest] { lock.withLock { sent } }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let answer = lock.withLock {
            sent.append(request)
            // The last answer repeats, so a test can script "waiting from here on".
            return answers.count > 1 ? answers.removeFirst() : answers[0]
        }
        switch answer {
        case .offline:
            throw URLError(.notConnectedToInternet)
        case .json(let status, let body):
            let response = HTTPURLResponse(
                url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil
            )!
            return (Data(body.utf8), response)
        }
    }
}

/// A clock that only moves when the sign-in sleeps, so polling runs instantly.
final class FakeClock: @unchecked Sendable {
    // @unchecked: every access to the two values goes through `lock`.
    private let lock = NSLock()
    private var current = Date(timeIntervalSinceReferenceDate: 800_000_000)
    private var sleeps: [Duration] = []

    var now: Date { lock.withLock { current } }
    var slept: [Duration] { lock.withLock { sleeps } }

    func sleep(_ duration: Duration) {
        lock.withLock {
            sleeps.append(duration)
            current += Double(duration.components.seconds)
        }
    }
}

/// Made-up values only (AGENTS.md → Demo data only in the repo).
enum Demo {
    static let identity = PlexClientIdentity(
        clientIdentifier: "demo-client-0001",
        version: "1.0",
        platform: "iOS",
        platformVersion: "26.1",
        device: "iPhone",
        deviceName: "Demo’s iPhone"
    )
    static let token = "demo-token-not-real"

    static func pin(id: Int = 4242, token: String? = nil, expiresIn: Int = 1800) -> String {
        let authToken = token.map { "\"\($0)\"" } ?? "null"
        return """
            {"id":\(id),"code":"demo-code-abc123","product":"B-Sides","trusted":false,\
            "clientIdentifier":"demo-client-0001","expiresIn":\(expiresIn),\
            "authToken":\(authToken)}
            """
    }

    static func signIn(_ plexTV: FakePlexTV, clock: FakeClock) -> PlexSignIn {
        PlexSignIn(
            identity: identity,
            transport: plexTV,
            now: { clock.now },
            sleep: { clock.sleep($0) }
        )
    }
}
