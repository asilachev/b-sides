import Foundation

/// How a track reaches the player from a Plex server (#9): the file itself when AVFoundation can
/// play it, else the server's transcoder.
///
/// Sources: Plex's OpenAPI description and python-plexapi, summarised in the #9 research
/// (`Part.key` as the stream path; the universal transcoder's parameters).
///
/// The token goes in the `X-Plex-Token` header (`headers(server:)`), not the URL (#187): when a
/// request fails, Apple's networking logs the URL in its own lines, which `PlexToken.redacting`
/// can't reach. That holds for the transcoder's HLS too: AVFoundation sends the asset's header
/// fields with every playlist and segment it asks for (docs/research.md → Token in a header).
public enum PlexStream: Hashable, Sendable {
    /// The file as stored, from `Part.key`. Gapless, and the server does no work.
    case direct(URL)
    /// HLS with AAC from the universal transcoder, for formats AVFoundation can't play.
    case transcode(URL)

    public var url: URL {
        switch self {
        case .direct(let url), .transcode(let url): url
        }
    }

    /// The parts of a Plex `Media`/`Part` that decide how to play a track.
    public struct Part: Hashable, Sendable {
        /// `Part.key`, such as `/library/parts/301/1681152176/file.flac`.
        public let key: String
        /// `Media.container`, such as `flac`, `mp4` or `mp3`.
        public let container: String?
        /// `Media.audioCodec`, such as `flac`, `alac`, `aac` or `mp3`.
        public let audioCodec: String?

        public init(key: String, container: String?, audioCodec: String?) {
            self.key = key
            self.container = container
            self.audioCodec = audioCodec
        }

        /// The first part of the track's first media, as Plex lists them; `nil` when the track
        /// has no file.
        public init?(_ track: PlexTrack) {
            guard let media = track.media.first, let part = media.parts.first else { return nil }
            self.init(
                key: part.key, container: part.container ?? media.container,
                audioCodec: media.audioCodec
            )
        }
    }

    /// The server to stream from and who is asking.
    public struct Server: Hashable, Sendable {
        /// The connection's base URL, such as `https://192-0-2-1.abc.plex.direct:32400`.
        public let url: URL
        /// The server's access token, sent in the `X-Plex-Token` header (#187).
        public let token: PlexToken
        /// `X-Plex-Client-Identifier`: this install's id, which the transcoder requires.
        public let clientIdentifier: String

        public init(url: URL, token: PlexToken, clientIdentifier: String) {
            self.url = url
            self.token = token
            self.clientIdentifier = clientIdentifier
        }
    }

    /// Codecs AVFoundation decodes (docs/plan.md → #9: FLAC, ALAC, AAC, MP3).
    public static let directCodecs: Set<String> = ["flac", "alac", "aac", "mp3"]
    /// Containers AVFoundation opens those codecs in. FLAC in Ogg, say, is not one of them.
    public static let directContainers: Set<String> = ["flac", "mp4", "m4a", "mp3", "aac"]

    /// Whether AVFoundation can play the part as stored. An unknown container or codec goes to
    /// the transcoder, which always gives something playable.
    public static func canPlayDirectly(_ part: Part) -> Bool {
        guard let container = part.container?.lowercased(),
            directContainers.contains(container)
        else { return false }
        // Plex sometimes leaves the codec out; the container alone then decides.
        guard let codec = part.audioCodec?.lowercased() else { return true }
        return directCodecs.contains(codec)
    }

    /// The stream for the track with `ratingKey`, whose media is `part`.
    public static func make(
        ratingKey: String, part: Part, server: Server, sessionID: UUID = UUID()
    ) -> PlexStream {
        if canPlayDirectly(part) {
            .direct(directURL(part: part, server: server))
        } else {
            .transcode(transcodeURL(ratingKey: ratingKey, server: server, sessionID: sessionID))
        }
    }

    /// What every request for a stream sends: the token, in a header (#187).
    public static func headers(server: Server) -> StreamHeaders {
        StreamHeaders(token: server.token)
    }

    /// `<server><Part.key>`, with no token: it goes in the header (#187).
    static func directURL(part: Part, server: Server) -> URL {
        url(server: server, path: part.key, query: [])
    }

    /// `<server>/music/:/transcode/universal/start.m3u8?…`, asking for HLS with AAC.
    ///
    /// No token in it either (#187): AVFoundation sends `AVURLAssetHTTPHeaderFieldsKey`'s headers
    /// with the variant playlists and the segments too, as a local HLS stream showed on macOS 27
    /// (docs/research.md → Token in a header).
    ///
    /// Not yet tried against a real server: the parameters follow the research, and #9's PR says
    /// so. The profile extra adds an HLS + AAC target, so a server that doesn't know B-Sides'
    /// client profile still picks a format AVFoundation plays.
    static func transcodeURL(ratingKey: String, server: Server, sessionID: UUID) -> URL {
        let session = sessionID.uuidString
        let profile =
            "add-transcode-target(type=musicProfile&context=streaming&protocol=hls"
            + "&container=mpegts&audioCodec=aac)"
        return url(
            server: server,
            path: "/music/:/transcode/universal/start.m3u8",
            query: [
                ("path", "/library/metadata/\(ratingKey)"),
                ("mediaIndex", "0"),
                ("partIndex", "0"),
                ("protocol", "hls"),
                ("directPlay", "0"),
                ("directStream", "0"),
                ("musicBitrate", "320"),
                ("transcodeSessionId", session),
                ("X-Plex-Session-Identifier", session),
                ("X-Plex-Client-Identifier", server.clientIdentifier),
                ("X-Plex-Product", "B-Sides"),
                ("X-Plex-Client-Profile-Extra", profile),
            ]
        )
    }

    /// Joins the server's URL, which may carry a path of its own behind a proxy, with `path`,
    /// and encodes every query value strictly: the profile extra holds `&`, `=` and brackets.
    private static func url(server: Server, path: String, query: [(String, String)]) -> URL {
        guard var components = URLComponents(url: server.url, resolvingAgainstBaseURL: false)
        else { preconditionFailure("A server URL always splits into components") }
        let base = components.percentEncodedPath.hasSuffix("/")
            ? String(components.percentEncodedPath.dropLast()) : components.percentEncodedPath
        components.percentEncodedPath = base + (path.hasPrefix("/") ? path : "/" + path)
        components.percentEncodedQuery = query.isEmpty
            ? nil
            : query.map { "\(encode($0.0))=\(encode($0.1))" }.joined(separator: "&")
        guard let url = components.url else {
            preconditionFailure("An encoded path and query always make a URL")
        }
        return url
    }

    private static let unreserved = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
    )

    private static func encode(_ value: String) -> String {
        // Only fails on invalid UTF-16, which a Swift String can't hold.
        value.addingPercentEncoding(withAllowedCharacters: unreserved) ?? value
    }
}

/// Keeps the Plex token out of logs and error text when it rides in a URL, where `PlexToken`'s
/// own placeholder can't help (AGENTS.md → Ground rules: the token never goes in logs or crash
/// text).
extension PlexToken {
    /// `text` with the value of every `X-Plex-Token` query parameter replaced.
    public static func redacting(_ text: String) -> String {
        // The name, and `=` or its encoded form, then the value up to the next separator.
        let pattern = /(?i)(X-Plex-Token(?:=|%3D))[^&\s"'<>#]+/
        return text.replacing(pattern) { match in "\(match.output.1)<redacted>" }
    }

    /// `url` as text, with its token replaced.
    public static func redacting(_ url: URL) -> String {
        redacting(url.absoluteString)
    }
}
