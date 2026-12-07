import Foundation

/// What the app asks of one Plex server's music. The real client (#6, #7) talks HTTP; the demo
/// one in `BSidesDemo` (#3) serves made-up fixtures to tests, previews and screenshots.
///
/// Building addresses (streams, covers) stays out of this protocol: those are URLs the player and
/// image loader fetch themselves.
public protocol PlexLibrary: Sendable {
    /// The server's library sections; music ones have `isMusic`.
    func sections() async throws -> [PlexSection]

    /// A page of a music section's artists, `size` items from `start`.
    func artists(section: String, start: Int, size: Int) async throws -> PlexPage<PlexArtist>

    /// A page of a music section's albums, `size` items from `start`.
    func albums(section: String, start: Int, size: Int) async throws -> PlexPage<PlexAlbum>

    /// An album's tracks, in disc and track order.
    func tracks(album ratingKey: String) async throws -> [PlexTrack]

    /// The image at a cover's `thumb` path, at least `size` pixels on each side.
    func cover(_ thumb: String, size: Int) async throws -> Data
}

/// What can go wrong talking to Plex, in terms the app can explain.
public enum PlexError: Error, Equatable, Sendable {
    /// Nothing at this path, such as a section or album that was deleted.
    case notFound(String)
}
