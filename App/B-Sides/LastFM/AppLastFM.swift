import BSidesKit
import Foundation
import Observation
import SwiftUI
import os

extension EnvironmentValues {
    /// Last.fm, for Settings (#129). `nil` when the build has no Last.fm key: the feature is hidden.
    @Entry var lastFM: AppLastFM?
}

/// The app's Last.fm (#129): connecting an account in Settings through Last.fm's web
/// authentication, and the `LastFMScrobbler` that follows the same play events as the listening
/// history (#130) once an account is connected. Nothing is sent before that.
///
/// The session lives like the Plex sign-in (#103): in a file only the user can read on the Mac,
/// in the Keychain on the iPhone; an isolated run (#74) has its own of each.
@MainActor
@Observable
final class AppLastFM {
    enum State: Equatable {
        case disconnected
        /// Waiting for the user to allow B-Sides on Last.fm's page.
        case connecting
        case connected(username: String)
        /// Last.fm refused the saved session: connect again.
        case expired(username: String)
    }

    private(set) var state = State.disconnected
    /// The last thing that went wrong while connecting, in words.
    private(set) var problem: String?
    /// Loves on Last.fm follow five-star ratings: five stars loves, less unloves.
    var lovesRatings: Bool {
        didSet { StorageLocation.defaults.set(lovesRatings, forKey: Self.lovesKey) }
    }

    @ObservationIgnored private let client: LastFMClient
    @ObservationIgnored private let store: any LastFMSessionStore
    @ObservationIgnored private var scrobbler: LastFMScrobbler?
    @ObservationIgnored private let web = WebSignIn()
    @ObservationIgnored private var pendingToken: String?

    static let lovesKey = "LastFMLovesRatings"
    private static let logger = Logger(subsystem: "com.silachev.bsides", category: "lastfm")

    /// The app's Last.fm, or `nil` when the build has no key.
    static func make() -> AppLastFM? {
        guard let config = LastFMConfig.fromBundle() else {
            logger.notice("Last.fm: hidden, the build has no key")
            return nil
        }
        let lastFM = AppLastFM(client: LastFMClient(config: config), store: sessionStore())
        logger.notice("Last.fm: offered, \(String(describing: lastFM.state), privacy: .public)")
        return lastFM
    }

    init(client: LastFMClient, store: any LastFMSessionStore) {
        self.client = client
        self.store = store
        lovesRatings = StorageLocation.defaults.bool(forKey: Self.lovesKey)
        if let session = try? store.load() {
            start(session)
        }
    }

    private static func sessionStore() -> any LastFMSessionStore {
        #if os(macOS)
        if let file = try? FileLastFMSessionStore.standard() { return file }
        #endif
        return KeychainLastFMSessionStore()
    }

    // MARK: Following plays

    /// A play event from the recorder.
    func handle(_ event: PlayEvent) {
        scrobbler?.handle(event)
        syncState()
    }

    /// A track was rated: love or unlove it, if the user asked for that.
    func rated(artist: String, title: String, stars: Double?) {
        guard lovesRatings, let scrobbler, !artist.isEmpty, !title.isEmpty else { return }
        scrobbler.love(artist: artist, track: title, loved: (stars ?? 0) >= 5)
    }

    /// The network or the app came back: send what waited.
    func flush() {
        scrobbler?.flush()
    }

    // MARK: Connecting

    func connect() async {
        problem = nil
        state = .connecting
        do {
            let token = try await client.token()
            pendingToken = token
            web.open(client.authorisationURL(token: token)) { [weak self] in
                // Last.fm sent the browser back, or the user closed the sheet: either way, try.
                Task { await self?.finishConnecting() }
            }
        } catch {
            fail(error)
        }
    }

    private func finishConnecting() async {
        guard let token = pendingToken else { return }
        pendingToken = nil
        do {
            let session = try await client.session(token: token)
            try store.save(session)
            start(session)
        } catch LastFMError.api(let code, _) where code == 14 || code == 15 {
            // Not authorised: the user closed the page without allowing B-Sides.
            state = .disconnected
        } catch {
            fail(error)
        }
    }

    func cancelConnecting() {
        web.close()
        pendingToken = nil
        if state == .connecting { state = .disconnected }
    }

    func disconnect() {
        try? store.remove()
        scrobbler = nil
        state = .disconnected
    }

    private func start(_ session: LastFMSession) {
        scrobbler = LastFMScrobbler(
            client: client, session: session, store: try? FileLastFMOutboxStore.standard())
        state = .connected(username: session.username)
    }

    private func syncState() {
        if let scrobbler, scrobbler.needsReconnect {
            state = .expired(username: scrobbler.session.username)
        }
    }

    private func fail(_ error: any Error) {
        Self.logger.error("Last.fm connect failed: \(String(describing: error), privacy: .public)")
        problem = (error as? LastFMError)?.isTemporary == true
            ? "Last.fm couldn't be reached. Check the connection and try again."
            : "Last.fm didn't connect. Try again."
        state = .disconnected
    }
}

/// The Last.fm section of Settings (#129): connect, who is connected, loves from ratings,
/// disconnect. Only in builds with a Last.fm key.
struct LastFMSettings: View {
    @Bindable var lastFM: AppLastFM

    var body: some View {
        Section {
            switch lastFM.state {
            case .disconnected:
                Button("Connect Last.fm…") { Task { await lastFM.connect() } }
            case .connecting:
                HStack {
                    ProgressView().controlSize(.small)
                    Text("Waiting for Last.fm…")
                    Spacer()
                    Button("Cancel") { lastFM.cancelConnecting() }
                }
            case .connected(let username):
                LabeledContent("Account", value: username)
                Toggle("Love tracks rated five stars", isOn: $lastFM.lovesRatings)
                Button("Disconnect", role: .destructive) { lastFM.disconnect() }
            case .expired(let username):
                LabeledContent("Account", value: username)
                Text("Last.fm no longer accepts this connection. Scrobbles wait until you connect again.")
                    .foregroundStyle(.secondary)
                Button("Connect Again…") { Task { await lastFM.connect() } }
            }
            if let problem = lastFM.problem {
                Text(problem).foregroundStyle(.secondary)
            }
        } header: {
            Text("Last.fm")
        } footer: {
            Text("Scrobbles what you play to your Last.fm profile: tracks over 30 seconds, once you've heard half or four minutes. Nothing is sent until you connect.")
        }
    }
}
