import Foundation

/// What can go wrong talking to plex.tv or keeping the credentials.
///
/// No case carries a token, a URL or a response body: an error's text ends up in alerts and logs,
/// and the token must never reach either (AGENTS.md → Ground rules).
public enum PlexError: Error, Equatable, Sendable {
    /// The response wasn't HTTP, or its body wasn't the JSON we expected.
    case invalidResponse
    /// plex.tv answered with a status code this call doesn't expect.
    case unexpectedStatus(Int)
    /// The PIN ran out before the user approved it; sign in has to start again.
    case pinExpired
    /// The Keychain refused a read or a write, with its `OSStatus`.
    case keychain(Int32)
}

extension PlexError: CustomStringConvertible {
    public var description: String {
        switch self {
        case .invalidResponse: "plex.tv sent a response B-Sides doesn't understand"
        case .unexpectedStatus(let status): "plex.tv answered with HTTP status \(status)"
        case .pinExpired: "The sign-in code expired before it was approved"
        case .keychain(let status): "The Keychain failed with status \(status)"
        }
    }
}
