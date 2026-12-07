/// The user's plex.tv token.
///
/// A wrapper rather than a `String` so that printing, logging or interpolating it shows a
/// placeholder: the token must never reach logs or crash text (AGENTS.md → Ground rules). Only
/// `value` gives the secret, for the `X-Plex-Token` header and the Keychain.
public struct PlexToken: Hashable, Sendable, CustomStringConvertible, CustomDebugStringConvertible,
    CustomReflectable
{
    public let value: String

    public init(_ value: String) {
        self.value = value
    }

    public var description: String { "PlexToken(redacted)" }
    public var debugDescription: String { description }
    /// `dump` and the debugger's variable view use this, so they don't show the value either.
    public var customMirror: Mirror { Mirror(self, children: []) }
}
