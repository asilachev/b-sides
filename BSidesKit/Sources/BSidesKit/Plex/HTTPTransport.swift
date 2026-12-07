import Foundation

/// Sends one HTTP request. Everything that talks to plex.tv or a Plex server goes through this, so
/// tests swap in a fake and never touch the network (#5).
public protocol HTTPTransport: Sendable {
    /// Sends `request` and returns the body and the response, whatever its status code: callers
    /// decide what a 401 or a 404 means. Throws only when no response arrived.
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

/// The real transport, over `URLSession`.
public struct URLSessionTransport: HTTPTransport {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw PlexError.invalidResponse }
        return (data, http)
    }
}
