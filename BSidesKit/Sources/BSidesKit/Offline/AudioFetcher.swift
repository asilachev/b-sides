import Foundation

/// Fetches a track's whole file to disk (#128). The app uses `URLSessionAudioFetcher`; tests
/// use a fake, so no test touches the network (AGENTS.md → Code layout → HTTPTransport).
public protocol AudioFetcher: Sendable {
    /// Writes what `url` serves to `destination`, a file that doesn't exist yet. Throws when the
    /// file couldn't be fetched whole.
    func fetch(_ url: URL, to destination: URL) async throws
}

public enum AudioFetchError: Error, Equatable, Sendable, CustomStringConvertible {
    /// The server answered with something other than the file.
    case status(Int)

    public var description: String {
        switch self {
        case .status(let code): "The server answered with HTTP status \(code)"
        }
    }
}

/// Fetches over `URLSession`, or copies a local file, as the demo's are (#128).
///
/// The URL carries the Plex token (`PlexStream`), so an error from here is redacted before it's
/// logged (`PlexToken.redacting`).
public struct URLSessionAudioFetcher: AudioFetcher {
    private let session: URLSession

    /// - Parameter session: `audioCache` unless a test or a caller needs its own.
    public init(session: URLSession = URLSessionAudioFetcher.audioCache) {
        self.session = session
    }

    /// The cache's own session (#186): apart from `URLSession.shared`, so whole-file fetches
    /// don't queue in front of the library's requests, with one connection per host, so the
    /// cache never opens more than one stream of its own beside the player's. Nothing goes in
    /// `URLCache`: the files are 40–220 MB and land in `AudioStore`.
    public static let audioCache: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.httpMaximumConnectionsPerHost = 1
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration)
    }()

    public func fetch(_ url: URL, to destination: URL) async throws {
        if url.isFileURL {
            try FileManager.default.copyItem(at: url, to: destination)
            return
        }
        let (temporary, response) = try await session.download(from: url)
        defer { try? FileManager.default.removeItem(at: temporary) }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw AudioFetchError.status(http.statusCode)
        }
        try FileManager.default.moveItem(at: temporary, to: destination)
    }
}
