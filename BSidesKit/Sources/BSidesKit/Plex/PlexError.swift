import Foundation

/// What can go wrong talking to Plex or plex.tv, or keeping the credentials, in terms the app can
/// explain.
///
/// No case carries a token, a full URL or a response body: an error's text ends up in alerts and
/// logs, and the token must never reach either (AGENTS.md → Ground rules).
public enum PlexError: Error, Equatable, Sendable {
    /// Nothing at this path, such as a section or album that was deleted (#3).
    case notFound(String)
    /// The response wasn't HTTP, or its body wasn't the JSON we expected.
    case invalidResponse
    /// plex.tv answered with a status code this call doesn't expect.
    case unexpectedStatus(Int)
    /// The PIN ran out before the user approved it; sign in has to start again.
    case pinExpired
    /// The Keychain refused a read or a write, with its `OSStatus`.
    case keychain(Int32)
    /// plex.tv or a server refused the token (HTTP 401): the user signed this device out, or the
    /// server's owner stopped sharing it (#6).
    case unauthorized
    /// No connection to the server answered (#6).
    case serverUnreachable
    /// The server is starting up or migrating its database and answers 503 to everything until it
    /// is ready; try again after `retryAfter` seconds when it says (#6).
    case serverStartingUp(retryAfter: Int?)
}

extension PlexError: CustomStringConvertible {
    public var description: String {
        switch self {
        case .notFound(let path): "Plex has nothing at \(path)"
        case .invalidResponse: "plex.tv sent a response B-Sides doesn't understand"
        case .unexpectedStatus(let status): "plex.tv answered with HTTP status \(status)"
        case .pinExpired: "The sign-in code expired before it was approved"
        case .keychain(let status): "The Keychain failed with status \(status)"
        case .unauthorized: "Plex didn't accept the token"
        case .serverUnreachable: "No connection to the server answered"
        case .serverStartingUp(let seconds?): "The server is starting up; try again in \(seconds) s"
        case .serverStartingUp(nil): "The server is starting up"
        }
    }
}
