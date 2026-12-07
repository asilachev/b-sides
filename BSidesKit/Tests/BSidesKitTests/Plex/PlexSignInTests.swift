import Foundation
import Testing

@testable import BSidesKit

/// docs/plan.md → #5: the headers every request sends.
@Suite("Plex client identity")
struct PlexClientIdentityTests {
    @Test("Every request names the app, the install and the device, and asks for JSON")
    func headers() {
        let request = Demo.identity.request(URL(string: "https://plex.tv/api/v2/user")!)
        let expected = [
            "Accept": "application/json",
            "X-Plex-Client-Identifier": "demo-client-0001",
            "X-Plex-Product": "B-Sides",
            "X-Plex-Version": "1.0",
            "X-Plex-Platform": "iOS",
            "X-Plex-Platform-Version": "26.1",
            "X-Plex-Device": "iPhone",
            "X-Plex-Device-Vendor": "Apple",
            "X-Plex-Device-Name": "Demo’s iPhone",
        ]
        for (name, value) in expected {
            #expect(request.value(forHTTPHeaderField: name) == value, "\(name)")
        }
        #expect(request.httpMethod == "GET")
    }

    @Test("The token goes in a header only when the call needs it")
    func tokenHeader() {
        let url = URL(string: "https://plex.tv/api/v2/user")!
        #expect(Demo.identity.request(url).value(forHTTPHeaderField: "X-Plex-Token") == nil)
        let signed = Demo.identity.request(url, token: PlexToken(Demo.token))
        #expect(signed.value(forHTTPHeaderField: "X-Plex-Token") == Demo.token)
        #expect(signed.url?.query == nil, "The token stays out of the URL, which ends up in logs")
    }

    @Test("The current identity names this platform and its version")
    func currentPlatform() {
        let identity = PlexClientIdentity.current(
            clientIdentifier: "demo-client-0001", version: "1.0", device: "Mac",
            deviceName: "Demo Mac"
        )
        #if os(macOS)
            #expect(identity.platform == "macOS")
        #else
            #expect(identity.platform == "iOS")
        #endif
        let major = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
        #expect(identity.platformVersion.hasPrefix("\(major)."))
    }
}

/// docs/plan.md → #5: the PIN flow against a fake plex.tv.
@Suite("Sign in with plex.tv")
struct PlexSignInTests {
    @Test("Creating a PIN asks plex.tv for a strong one and reads its id, code and lifetime")
    func createPIN() async throws {
        let plexTV = FakePlexTV([.json(201, Demo.pin(expiresIn: 900))])
        let clock = FakeClock()
        let pin = try await Demo.signIn(plexTV, clock: clock).createPIN()

        #expect(pin == PlexPIN(id: 4242, code: "demo-code-abc123", expiresAt: clock.now + 900))
        let request = try #require(plexTV.requests.first)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.absoluteString == "https://plex.tv/api/v2/pins?strong=true")
        #expect(request.value(forHTTPHeaderField: "X-Plex-Client-Identifier") == "demo-client-0001")
        #expect(request.value(forHTTPHeaderField: "X-Plex-Product") == "B-Sides")
    }

    @Test("A PIN plex.tv refuses to create is an error with its status")
    func createPINRefused() async {
        let plexTV = FakePlexTV([.json(429, #"{"errors":[]}"#)])
        await #expect(throws: PlexError.unexpectedStatus(429)) {
            try await Demo.signIn(plexTV, clock: FakeClock()).createPIN()
        }
    }

    @Test("The sign-in page carries the client and the code in its fragment, encoded")
    func authURL() {
        let signIn = Demo.signIn(FakePlexTV([.offline]), clock: FakeClock())
        let pin = PlexPIN(id: 1, code: "demo-code-abc123", expiresAt: .distantFuture)
        #expect(
            signIn.authURL(for: pin).absoluteString
                == "https://app.plex.tv/auth#?clientID=demo-client-0001&code=demo-code-abc123"
                + "&context%5Bdevice%5D%5Bproduct%5D=B-Sides"
        )
    }

    @Test("A PIN without a token is waiting")
    func waiting() async throws {
        let clock = FakeClock()
        let signIn = Demo.signIn(FakePlexTV([.json(200, Demo.pin())]), clock: clock)
        let pin = PlexPIN(id: 4242, code: "demo-code-abc123", expiresAt: clock.now + 60)
        #expect(try await signIn.check(pin) == .waiting)
    }

    @Test("A PIN with a token is approved")
    func approved() async throws {
        let clock = FakeClock()
        let plexTV = FakePlexTV([.json(200, Demo.pin(token: Demo.token))])
        let pin = PlexPIN(id: 4242, code: "demo-code-abc123", expiresAt: clock.now + 60)
        #expect(
            try await Demo.signIn(plexTV, clock: clock).check(pin)
                == .approved(PlexToken(Demo.token))
        )
        #expect(plexTV.requests.first?.url?.absoluteString == "https://plex.tv/api/v2/pins/4242")
    }

    @Test("A PIN past its lifetime, or one plex.tv no longer knows, is expired")
    func expired() async throws {
        let clock = FakeClock()
        let pin = PlexPIN(id: 4242, code: "demo-code-abc123", expiresAt: clock.now)
        let stale = Demo.signIn(FakePlexTV([.json(200, Demo.pin())]), clock: clock)
        #expect(try await stale.check(pin) == .expired)
        let forgotten = Demo.signIn(FakePlexTV([.json(404, "{}")]), clock: clock)
        #expect(try await forgotten.check(pin) == .expired)
    }

    @Test("Waiting polls once a second until the user approves, then returns the token")
    func waitsForApproval() async throws {
        let clock = FakeClock()
        let plexTV = FakePlexTV([
            .json(200, Demo.pin()), .json(200, Demo.pin()), .json(200, Demo.pin()),
            .json(200, Demo.pin(token: Demo.token)),
        ])
        let pin = PlexPIN(id: 4242, code: "demo-code-abc123", expiresAt: clock.now + 60)
        let token = try await Demo.signIn(plexTV, clock: clock).waitForApproval(of: pin)
        #expect(token == PlexToken(Demo.token))
        #expect(plexTV.requests.count == 4)
        #expect(clock.slept == [.seconds(1), .seconds(1), .seconds(1)])
    }

    @Test("Waiting ends with an error when the PIN expires before approval")
    func waitExpires() async throws {
        let clock = FakeClock()
        let plexTV = FakePlexTV([.json(200, Demo.pin())])
        let pin = PlexPIN(id: 4242, code: "demo-code-abc123", expiresAt: clock.now + 5)
        await #expect(throws: PlexError.pinExpired) {
            try await Demo.signIn(plexTV, clock: clock).waitForApproval(of: pin)
        }
        #expect(clock.slept.count == 5)
    }

    @Test("A dropped connection doesn't end the wait")
    func waitSurvivesOffline() async throws {
        let clock = FakeClock()
        let plexTV = FakePlexTV([.offline, .offline, .json(200, Demo.pin(token: Demo.token))])
        let pin = PlexPIN(id: 4242, code: "demo-code-abc123", expiresAt: clock.now + 60)
        let token = try await Demo.signIn(plexTV, clock: clock).waitForApproval(of: pin)
        #expect(token == PlexToken(Demo.token))
    }

    @Test("A rate-limited poll backs off before asking again")
    func waitBacksOff() async throws {
        let clock = FakeClock()
        let plexTV = FakePlexTV([
            .json(429, "{}"), .json(429, "{}"), .json(200, Demo.pin()),
            .json(200, Demo.pin(token: Demo.token)),
        ])
        let pin = PlexPIN(id: 4242, code: "demo-code-abc123", expiresAt: clock.now + 60)
        _ = try await Demo.signIn(plexTV, clock: clock).waitForApproval(of: pin)
        #expect(clock.slept == [.seconds(2), .seconds(4), .seconds(1)])
    }

    @Test("A PIN that stays rate-limited still expires on time")
    func rateLimitedExpires() async throws {
        let clock = FakeClock()
        let plexTV = FakePlexTV([.json(429, "{}")])
        let pin = PlexPIN(id: 4242, code: "demo-code-abc123", expiresAt: clock.now + 60)
        await #expect(throws: PlexError.pinExpired) {
            try await Demo.signIn(plexTV, clock: clock).waitForApproval(of: pin)
        }
    }

    @Test("Cancelling the wait, as closing the sign-in sheet does, stops polling")
    func waitCancels() async throws {
        let plexTV = FakePlexTV([.json(200, Demo.pin())])
        let signIn = PlexSignIn(
            identity: Demo.identity, transport: plexTV,
            sleep: { _ in try await Task.sleep(for: .seconds(60)) }
        )
        let pin = PlexPIN(id: 4242, code: "demo-code-abc123", expiresAt: .distantFuture)
        let wait = Task { try await signIn.waitForApproval(of: pin) }
        wait.cancel()
        await #expect(throws: CancellationError.self) { try await wait.value }
    }
}
