import CryptoKit
import Foundation

/// Why Last.fm didn't take a request.
public enum LastFMError: Error, Hashable, Sendable, CustomStringConvertible {
    /// Last.fm's own error, by its code (https://www.last.fm/api/errorcodes).
    case api(code: Int, message: String)
    /// No answer, or one that wasn't Last.fm's JSON.
    case unreachable
    case invalidResponse

    /// Worth trying again later: the network, Last.fm being down or busy, or the rate limit.
    public var isTemporary: Bool {
        switch self {
        case .unreachable: true
        case .invalidResponse: true
        case .api(let code, _): [8, 11, 16, 29].contains(code)
        }
    }

    /// The session was revoked or is no longer valid: the user has to connect again.
    public var needsReconnect: Bool {
        if case .api(let code, _) = self { return code == 9 }
        return false
    }

    public var description: String {
        switch self {
        case .api(let code, let message): "Last.fm error \(code): \(message)"
        case .unreachable: "Last.fm couldn't be reached"
        case .invalidResponse: "Last.fm's answer couldn't be read"
        }
    }
}

/// One scrobble, as `track.scrobble` takes it.
public struct LastFMScrobble: Hashable, Sendable, Codable {
    public var artist: String
    public var track: String
    public var album: String?
    /// When the track started, in seconds since 1970 (UTC), as Last.fm wants it.
    public var timestamp: Int
    /// In seconds.
    public var duration: Int?

    public init(artist: String, track: String, album: String?, timestamp: Int, duration: Int?) {
        self.artist = artist
        self.track = track
        self.album = album
        self.timestamp = timestamp
        self.duration = duration
    }
}

/// Last.fm's API 2.0 (https://www.last.fm/api), the calls B-Sides makes (#129): web
/// authentication, now playing, scrobbles and loves. Every request goes through `HTTPTransport`,
/// so tests answer it with a fake Last.fm, and every call but `auth.getToken` and the
/// authorisation page is signed with `api_sig`.
public struct LastFMClient: Sendable {
    public static let endpoint = URL(string: "https://ws.audioscrobbler.com/2.0/")!
    public static let authPage = URL(string: "https://www.last.fm/api/auth/")!
    /// Where Last.fm sends the browser back after the user allows access.
    public static let callbackScheme = "bsides"
    /// The most scrobbles one `track.scrobble` takes.
    public static let batchSize = 50

    public let config: LastFMConfig
    private let transport: any HTTPTransport

    public init(config: LastFMConfig, transport: any HTTPTransport = URLSessionTransport()) {
        self.config = config
        self.transport = transport
    }

    // MARK: Authentication

    /// A token for the user to authorise (`auth.getToken`).
    public func token() async throws -> String {
        let json = try await call("auth.getToken", [:], post: false)
        guard let token = json["token"] as? String, !token.isEmpty else { throw LastFMError.invalidResponse }
        return token
    }

    /// The page where the user allows B-Sides, then comes back to `bsides://lastfm`.
    public func authorisationURL(token: String) -> URL {
        var components = URLComponents(url: Self.authPage, resolvingAgainstBaseURL: false)!
        components.queryItems = [
            URLQueryItem(name: "api_key", value: config.apiKey),
            URLQueryItem(name: "token", value: token),
            URLQueryItem(name: "cb", value: "\(Self.callbackScheme)://lastfm"),
        ]
        return components.url!
    }

    /// The session for a token the user authorised (`auth.getSession`).
    public func session(token: String) async throws -> LastFMSession {
        let json = try await call("auth.getSession", ["token": token], post: false)
        guard let session = json["session"] as? [String: Any], let name = session["name"] as? String,
            let key = session["key"] as? String
        else { throw LastFMError.invalidResponse }
        return LastFMSession(username: name, key: LastFMSessionKey(key))
    }

    // MARK: Listening

    public func updateNowPlaying(
        artist: String, track: String, album: String?, duration: Int?, session: LastFMSession
    ) async throws {
        var parameters = ["artist": artist, "track": track, "sk": session.key.value]
        if let album, !album.isEmpty { parameters["album"] = album }
        if let duration { parameters["duration"] = String(duration) }
        _ = try await call("track.updateNowPlaying", parameters, post: true)
    }

    /// Sends up to `batchSize` scrobbles in one request.
    public func scrobble(_ scrobbles: [LastFMScrobble], session: LastFMSession) async throws {
        precondition(scrobbles.count <= Self.batchSize, "Last.fm takes at most 50 scrobbles a request")
        var parameters = ["sk": session.key.value]
        for (index, scrobble) in scrobbles.enumerated() {
            parameters["artist[\(index)]"] = scrobble.artist
            parameters["track[\(index)]"] = scrobble.track
            parameters["timestamp[\(index)]"] = String(scrobble.timestamp)
            if let album = scrobble.album, !album.isEmpty { parameters["album[\(index)]"] = album }
            if let duration = scrobble.duration { parameters["duration[\(index)]"] = String(duration) }
        }
        _ = try await call("track.scrobble", parameters, post: true)
    }

    /// `track.love` or `track.unlove`.
    public func love(artist: String, track: String, loved: Bool, session: LastFMSession) async throws {
        _ = try await call(
            loved ? "track.love" : "track.unlove",
            ["artist": artist, "track": track, "sk": session.key.value], post: true)
    }

    // MARK: Requests

    /// `api_sig`: every parameter but `format` and `callback`, sorted by name, each name followed
    /// by its value, then the secret, as an MD5 hex digest (https://www.last.fm/api/authspec §8).
    static func signature(_ parameters: [String: String], secret: String) -> String {
        let text = parameters.filter { $0.key != "format" && $0.key != "callback" }
            .sorted { $0.key < $1.key }
            .map { $0.key + $0.value }
            .joined() + secret
        // Last.fm's signature is MD5 by its spec; it signs, it doesn't protect a secret.
        return Insecure.MD5.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private func call(_ method: String, _ extra: [String: String], post: Bool) async throws -> [String: Any] {
        var parameters = extra
        parameters["method"] = method
        parameters["api_key"] = config.apiKey
        parameters["api_sig"] = Self.signature(parameters, secret: config.secret)
        parameters["format"] = "json"
        let body = Self.formEncoded(parameters)
        var request: URLRequest
        if post {
            request = URLRequest(url: Self.endpoint)
            request.httpMethod = "POST"
            request.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
            request.httpBody = Data(body.utf8)
        } else {
            request = URLRequest(url: URL(string: Self.endpoint.absoluteString + "?" + body)!)
        }
        request.setValue("B-Sides", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 20
        let data: Data
        do {
            (data, _) = try await transport.send(request)
        } catch {
            throw LastFMError.unreachable
        }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw LastFMError.invalidResponse
        }
        if let code = json["error"] as? Int {
            throw LastFMError.api(code: code, message: json["message"] as? String ?? "")
        }
        return json
    }

    /// `application/x-www-form-urlencoded`, with everything but unreserved characters escaped.
    static func formEncoded(_ parameters: [String: String]) -> String {
        // ASCII only: `alphanumerics` would let other scripts' letters through unescaped.
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return parameters.sorted { $0.key < $1.key }.map { key, value in
            let name = key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key
            let text = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
            return name + "=" + text
        }.joined(separator: "&")
    }
}
