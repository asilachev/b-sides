import Foundation

/// Something that stopped the connect flow, in words the app shows, and what the user can do
/// about it (#55: "offline or a sleeping server is said in words, with a retry").
///
/// Built from errors that never carry a token (`PlexError`), so the words are safe to show and to
/// log (AGENTS.md → Ground rules).
public struct ConnectProblem: Hashable, Sendable {
    /// What the button under the message does.
    public enum Recovery: Hashable, Sendable {
        /// Run the step that failed again.
        case retry
        /// plex.tv or the server no longer accepts the account: sign in again.
        case signIn
        /// The chosen server is gone or empty: pick another one.
        case chooseServer
    }

    public var message: String
    public var recovery: Recovery

    public init(message: String, recovery: Recovery) {
        self.message = message
        self.recovery = recovery
    }

    /// The words for `error`, raised while talking to `serverName`, or to plex.tv when it's `nil`.
    public init(_ error: any Error, serverName: String? = nil) {
        switch error {
        case let error as PlexError:
            self = Self.plex(error, serverName: serverName)
        case let error as ConnectError:
            self = Self.connect(error)
        case let error as URLError:
            self = Self.network(error, serverName: serverName)
        case LibraryStoreError.newerSchema:
            self.init(
                message: "A newer version of B-Sides saved this library. Update B-Sides to open it.",
                recovery: .retry)
        default:
            self.init(
                message: "Something went wrong: \(error.localizedDescription)", recovery: .retry)
        }
    }

    private static func plex(_ error: PlexError, serverName: String?) -> ConnectProblem {
        switch error {
        case .serverUnreachable:
            ConnectProblem(
                message: PlexServerStatus.offline.message(serverName: serverName ?? "Your Plex server"),
                recovery: .retry)
        case .serverStartingUp(let retryAfter):
            ConnectProblem(
                message: PlexServerStatus.startingUp(retryAfter: retryAfter)
                    .message(serverName: serverName ?? "Your Plex server"),
                recovery: .retry)
        case .unauthorized:
            if let serverName {
                ConnectProblem(
                    message: PlexServerStatus.unauthorized.message(serverName: serverName),
                    recovery: .signIn)
            } else {
                ConnectProblem(
                    message: "plex.tv signed B-Sides out on this device. Sign in again.",
                    recovery: .signIn)
            }
        case .pinExpired:
            ConnectProblem(
                message: "The sign-in code ran out before it was approved. Try again.",
                recovery: .retry)
        case .keychain(let status):
            ConnectProblem(
                message: "B-Sides couldn’t use the Keychain (status \(status)). Try again.",
                recovery: .retry)
        case .notFound:
            ConnectProblem(
                message: "\(serverName ?? "The server") no longer has this library. Choose another one.",
                recovery: .chooseServer)
        case .invalidResponse, .unexpectedStatus:
            ConnectProblem(
                message: "\(serverName ?? "plex.tv") sent an answer B-Sides doesn’t understand. Try again in a moment.",
                recovery: .retry)
        }
    }

    private static func connect(_ error: ConnectError) -> ConnectProblem {
        switch error {
        case .serverGone(let name):
            ConnectProblem(
                message: "\(name) is no longer on your Plex account. Choose another server.",
                recovery: .chooseServer)
        case .notSignedIn:
            ConnectProblem(message: "You’re signed out. Sign in to Plex.", recovery: .signIn)
        case .serverLibraryUnavailable:
            ConnectProblem(
                message: "This build of B-Sides can’t load music from a Plex server yet. Try the demo in the meantime.",
                recovery: .retry)
        }
    }

    private static func network(_ error: URLError, serverName: String?) -> ConnectProblem {
        switch error.code {
        case .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff,
            .networkConnectionLost:
            ConnectProblem(
                message: "You’re offline. Check your connection and try again.", recovery: .retry)
        default:
            if let serverName {
                ConnectProblem(
                    message: PlexServerStatus.offline.message(serverName: serverName),
                    recovery: .retry)
            } else {
                ConnectProblem(
                    message: "Can’t reach plex.tv right now. Check your connection and try again.",
                    recovery: .retry)
            }
        }
    }
}

/// What the connect flow itself can run into, beyond Plex's own errors.
public enum ConnectError: Error, Hashable, Sendable {
    /// The saved server isn't in plex.tv's list any more: its owner stopped sharing it, or it was
    /// removed from the account.
    case serverGone(name: String)
    /// No token in the Keychain.
    case notSignedIn
    /// No HTTP `PlexLibrary` in this build yet: it arrives with #47.
    case serverLibraryUnavailable
}
