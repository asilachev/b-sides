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
    public init() {
        do {
            fixtures = try Fixtures.load()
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
        guard let tracks = fixtures.tracksByAlbum[ratingKey] else {
            throw PlexError.notFound("/library/metadata/\(ratingKey)/children")
        }
        return tracks
    }

    /// One track by its rating key, as `/library/metadata/{key}` answers (#43).
    /// A lyrics stream's text (#80), from `lyrics.json`, which `scripts/demo-library.py` writes.
    public func lyrics(stream id: Int) async throws -> String? {
        guard let text = fixtures.lyrics[String(id)] else {
            throw PlexError.notFound("/library/streams/\(id)")
        }
        return text
    }

    /// An album's or artist's made-up summary (#80).
    public func summary(ratingKey: String) async throws -> String? {
        fixtures.summaries[ratingKey]
    }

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
    /// Lyrics by their stream's id (#80).
    let lyrics: [String: String]
    /// Albums' and artists' summaries by rating key (#80).
    let summaries: [String: String]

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
            ),
            lyrics: try JSONDecoder().decode([String: String].self, from: data("lyrics")),
            summaries: Dictionary(
                (try decode("albums") + decode("artists") as [PlexSummary])
                    .compactMap { item in item.summary.map { (item.ratingKey, $0) } },
                uniquingKeysWith: { first, _ in first })
        )
    }

    private static func decode<Item: Decodable & Sendable>(_ name: String) throws -> [Item] {
        try JSONDecoder().decode(PlexResponse<PlexPage<Item>>.self, from: data(name))
            .mediaContainer.items
    }

    private static func data(_ name: String) throws -> Data {
        guard
            let url = Bundle.module.url(
                forResource: name, withExtension: "json", subdirectory: "DemoLibrary")
        else {
            throw PlexError.notFound("DemoLibrary/\(name).json")
        }
        return try Data(contentsOf: url)
    }
}
