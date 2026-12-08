import BSidesKit
import Foundation

/// A Plex server with a made-up music library, for tests, SwiftUI previews and screenshots (#3).
/// Every artist, album and track is invented (`scripts/demo-library.py`), and every cover is drawn
/// by `DemoCover`, so nothing real ever reaches the repo (AGENTS.md → Ground rules).
///
/// It answers like a server: paged lists, Plex's JSON, and `PlexError.notFound` for unknown keys.
public struct DemoPlexLibrary: PlexLibrary {
    /// The music section's key.
    public static let musicSection = "7"

    private let fixtures: Fixtures

    /// Loads the fixtures from the bundle. They ship with the package, so a failure is a bug in
    /// the package, not a runtime condition.
    ///
    /// - Parameter copies: how many times the albums repeat, for trying a big library (#108):
    ///   84 copies of the 120 albums make 10,080. A copy's rating key ends in `~n` and shares the
    ///   original's tracks and cover.
    public init(copies: Int = 1) {
        do {
            fixtures = try Fixtures.load().repeated(max(copies, 1))
        } catch {
            preconditionFailure("The demo library's fixtures don't decode: \(error)")
        }
    }

    /// Every album, for previews that want them all at once.
    public var allAlbums: [PlexAlbum] { fixtures.albums }

    public func sections() async throws -> [PlexSection] {
        fixtures.sections
    }

    public func artists(section: String, start: Int, size: Int) async throws -> PlexPage<PlexArtist> {
        try page(of: fixtures.artists, section: section, start: start, size: size)
    }

    public func albums(section: String, start: Int, size: Int) async throws -> PlexPage<PlexAlbum> {
        try page(of: fixtures.albums, section: section, start: start, size: size)
    }

    // The server-side filters of an incremental refresh (#7), answered from the fixtures.

    public func artists(
        section: String, updatedSince: Int, start: Int, size: Int
    ) async throws -> PlexPage<PlexArtist> {
        try page(
            of: fixtures.artists.filter { ($0.updatedAt ?? 0) >= updatedSince },
            section: section, start: start, size: size)
    }

    public func albums(
        section: String, updatedSince: Int, start: Int, size: Int
    ) async throws -> PlexPage<PlexAlbum> {
        try page(
            of: fixtures.albums.filter { ($0.updatedAt ?? 0) >= updatedSince },
            section: section, start: start, size: size)
    }

    public func ratingKeys(section: String, kind: PlexItemKind) async throws -> [String] {
        switch kind {
        case .artist: try page(of: fixtures.artists, section: section, start: 0, size: .max).items.map(\.ratingKey)
        case .album: try page(of: fixtures.albums, section: section, start: 0, size: .max).items.map(\.ratingKey)
        }
    }

    public func tracks(album ratingKey: String) async throws -> [PlexTrack] {
        guard let tracks = fixtures.tracksByAlbum[Fixtures.original(ratingKey)] else {
            throw PlexError.notFound("/library/metadata/\(ratingKey)/children")
        }
        return tracks
    }

    /// One track by its rating key, as `/library/metadata/{key}` answers (#43).
    public func track(ratingKey: String) async throws -> PlexTrack {
        guard let track = fixtures.tracksByKey[ratingKey] else {
            throw PlexError.notFound("/library/metadata/\(ratingKey)")
        }
        return track
    }

    public func cover(_ thumb: String, size: Int) async throws -> Data {
        guard let album = fixtures.albumsByThumb[thumb] else {
            throw PlexError.notFound(thumb)
        }
        return try DemoCover(album: album).png(size: size)
    }

    private func page<Item>(
        of items: [Item], section: String, start: Int, size: Int
    ) throws -> PlexPage<Item> {
        guard section == Self.musicSection else {
            throw PlexError.notFound("/library/sections/\(section)/all")
        }
        let lower = min(max(start, 0), items.count)
        let upper = lower + min(max(size, 0), items.count - lower)
        return PlexPage(items: Array(items[lower..<upper]), offset: lower, totalSize: items.count)
    }
}

/// The decoded JSON files in `DemoLibrary/`.
private struct Fixtures: Sendable {
    let sections: [PlexSection]
    let artists: [PlexArtist]
    let albums: [PlexAlbum]
    let tracksByAlbum: [String: [PlexTrack]]
    let tracksByKey: [String: PlexTrack]
    let albumsByThumb: [String: PlexAlbum]

    /// The albums `copies` times over, the copies' rating keys ending in `~n`.
    func repeated(_ copies: Int) -> Fixtures {
        guard copies > 1 else { return self }
        let more = (1..<copies).flatMap { copy in
            albums.map { album in
                PlexAlbum(
                    ratingKey: "\(album.ratingKey)~\(copy)", title: album.title, titleSort: album.titleSort,
                    parentRatingKey: album.parentRatingKey, parentTitle: album.parentTitle, year: album.year,
                    originallyAvailableAt: album.originallyAvailableAt, studio: album.studio,
                    thumb: album.thumb, leafCount: album.leafCount, viewCount: album.viewCount,
                    lastViewedAt: album.lastViewedAt, userRating: album.userRating, addedAt: album.addedAt,
                    updatedAt: album.updatedAt, genres: album.genres, ultraBlurColors: album.ultraBlurColors)
            }
        }
        return Fixtures(
            sections: sections, artists: artists, albums: albums + more, tracksByAlbum: tracksByAlbum,
            tracksByKey: tracksByKey, albumsByThumb: albumsByThumb)
    }

    /// A copy's original rating key.
    static func original(_ ratingKey: String) -> String {
        ratingKey.split(separator: "~").first.map(String.init) ?? ratingKey
    }

    static func load() throws -> Fixtures {
        let albums: [PlexAlbum] = try decode("albums")
        let tracks: [PlexTrack] = try decode("tracks")
        let byAlbum = Dictionary(grouping: tracks) { $0.parentRatingKey ?? "" }
            .mapValues { $0.sorted { ($0.parentIndex ?? 1, $0.index ?? 0) < ($1.parentIndex ?? 1, $1.index ?? 0) } }
        return Fixtures(
            sections: try decode("sections"),
            artists: try decode("artists"),
            albums: albums,
            tracksByAlbum: byAlbum,
            tracksByKey: Dictionary(tracks.map { ($0.ratingKey, $0) }, uniquingKeysWith: { first, _ in first }),
            albumsByThumb: Dictionary(
                albums.compactMap { album in album.thumb.map { ($0, album) } },
                uniquingKeysWith: { first, _ in first }
            )
        )
    }

    private static func decode<Item: Decodable & Sendable>(_ name: String) throws -> [Item] {
        guard
            let url = Bundle.module.url(
                forResource: name, withExtension: "json", subdirectory: "DemoLibrary")
        else {
            throw PlexError.notFound("DemoLibrary/\(name).json")
        }
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(PlexResponse<PlexPage<Item>>.self, from: data)
            .mediaContainer.items
    }
}
