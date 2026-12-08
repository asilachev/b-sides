import Foundation

/// Plays tracks from a Plex server (#43): the stream comes from `PlexStream.make`, built from the
/// track's `Media` and `Part`, on the connection that answers now, with the server's own token.
///
/// The track's details come from the catalog when the app listed its album, and else from the
/// server, as for a queue restored at launch.
public struct PlexTrackSource: TrackSource {
    public let connection: PlexServerConnection
    public let catalog: TrackCatalog

    public init(connection: PlexServerConnection, catalog: TrackCatalog) {
        self.connection = connection
        self.catalog = catalog
    }

    public func track(for item: String) async throws -> PlayableTrack {
        let info: TrackInfo
        if let known = await catalog.info(for: item), known.part != nil {
            info = known
        } else {
            info = TrackInfo(try await PlexServerLibrary(connection: connection).track(ratingKey: item))
            await catalog.remember([info])
        }
        guard let part = info.part else {
            // A track Plex lists with no file, such as one whose file was deleted.
            throw PlexError.notFound("/library/metadata/\(item)")
        }
        let server = try await connection.streamServer()
        let stream = PlexStream.make(ratingKey: item, part: part, server: server)
        return PlayableTrack(
            item: item, title: info.title, artist: info.artist, album: info.album,
            duration: info.duration, streamURL: stream.url,
            streamHeaders: PlexStream.headers(server: server), albumID: info.albumID)
    }
}

/// The source the player asks, which the app points at the library that's open: the demo's,
/// a server's, or none (#43). `Player` keeps one source for its life, and there's one player per
/// app, so this stands between them.
public actor RoutingTrackSource: TrackSource {
    private var source: (any TrackSource)?

    public init(_ source: (any TrackSource)? = nil) {
        self.source = source
    }

    public func use(_ source: (any TrackSource)?) {
        self.source = source
    }

    public func track(for item: String) async throws -> PlayableTrack {
        guard let source else { throw PlaybackUnavailable.noLibrary }
        return try await source.track(for: item)
    }
}

/// Why nothing can play.
public enum PlaybackUnavailable: Error, Hashable, Sendable, CustomStringConvertible {
    /// No library is open, such as before the server answered.
    case noLibrary
    /// The server can't be reached and the track isn't on this device (#128).
    case notOnDevice

    public var description: String {
        switch self {
        case .noLibrary: "No library is open."
        case .notOnDevice: "The server can't be reached, and this track isn't on this device."
        }
    }
}
