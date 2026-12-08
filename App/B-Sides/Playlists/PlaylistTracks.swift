import BSidesKit
import Foundation

/// A playlist's tracks as a view lists them and Play queues them (#127): a smart playlist's,
/// worked out on the device, or a Plex playlist's, as the server sends them.
struct PlaylistTracks: Sendable {
    struct Row: Identifiable, Hashable, Sendable {
        /// The row's place and the track's rating key: a Plex playlist may hold a track twice.
        let id: String
        let title: String
        let artist: String
        let album: String
        let albumID: String?
        /// In seconds.
        let duration: Double?
    }

    var rows: [Row] = []
    /// What a smart playlist matched before its tracks were listed.
    var albumCount = 0
    /// Albums whose tracks couldn't be listed (offline, or past the listing budget).
    var unlistedAlbums = 0
    var isLimited = false

    // What Play needs: one of these is set.
    var smartTracks: [Track] = []
    var smartAlbums: [Album] = []
    var plexTracks: [PlexTrack] = []

    var duration: Double { rows.reduce(0) { $0 + ($1.duration ?? 0) } }
}

extension PlaylistLibrary {
    /// A smart playlist's tracks, listing from the server the albums whose tracks aren't known,
    /// and keeping what was listed for the next time.
    func tracks(of playlist: SmartPlaylist, model: ConnectModel) async -> PlaylistTracks? {
        guard let library else { return nil }
        let server = model.library
        let evaluator = SmartPlaylistEvaluator(playlist)
        let work = Task.detached(priority: .userInitiated) {
            let result = evaluator.evaluate(library)
            let tracks = await evaluator.tracks(of: result, known: library.tracks) { album in
                guard let server else { throw PlexError.serverUnreachable }
                return try await server.tracks(album: album.id).map(Track.init)
            }
            return (result, tracks)
        }
        // Leaving the page stops the listing: a detached task doesn't inherit cancellation.
        let resolved = await withTaskCancellationHandler {
            await work.value
        } onCancel: {
            work.cancel()
        }
        guard !Task.isCancelled else { return nil }
        remember(resolved.1.listed)
        let albums = Dictionary(
            resolved.1.albums.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var output = PlaylistTracks()
        output.rows = resolved.1.tracks.enumerated().map { index, track in
            let album = track.albumID.flatMap { albums[$0] }
            return PlaylistTracks.Row(
                id: "\(index)-\(track.id)", title: track.title,
                artist: track.artistName ?? album?.artistName ?? "", album: album?.title ?? "",
                albumID: track.albumID, duration: track.duration)
        }
        output.albumCount = resolved.0.entries.count
        output.unlistedAlbums = resolved.1.unlistedAlbums
        output.isLimited = resolved.1.isLimited
        output.smartTracks = resolved.1.tracks
        output.smartAlbums = resolved.1.albums
        return output
    }

    /// A Plex playlist's tracks, as the server lists them.
    func tracks(of playlist: PlexPlaylist, model: ConnectModel) async throws -> PlaylistTracks {
        guard let server = model.library else { throw PlexError.serverUnreachable }
        let tracks = try await server.tracks(playlist: playlist)
        var output = PlaylistTracks()
        output.rows = tracks.enumerated().map { index, track in
            PlaylistTracks.Row(
                id: "\(index)-\(track.ratingKey)", title: track.title, artist: track.artist ?? "",
                album: track.parentTitle ?? "", albumID: track.parentRatingKey,
                duration: track.duration.map { Double($0) / 1000 })
        }
        output.albumCount = Set(tracks.compactMap(\.parentRatingKey)).count
        output.plexTracks = tracks
        return output
    }
}
