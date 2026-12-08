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

    // Details (#126): `/library/metadata/{key,key,…}` answers every item it knows, with all its
    // tags, and leaves out the keys it doesn't.

    public func artists(section: String, ratingKeys: [String]) async throws -> [PlexArtist] {
        ratingKeys.compactMap { fixtures.artistsByKey[$0] }
    }

    public func albums(section: String, ratingKeys: [String]) async throws -> [PlexAlbum] {
        ratingKeys.compactMap { fixtures.albumsByKey[$0] }
    }

    public func tracks(album ratingKey: String) async throws -> [PlexTrack] {
        guard let tracks = fixtures.tracksByAlbum[Fixtures.original(ratingKey)] else {
            throw PlexError.notFound("/library/metadata/\(ratingKey)/children")
        }
        return tracks
    }

    public func tracks(ratingKeys: [String]) async throws -> [PlexTrack] {
        ratingKeys.compactMap { fixtures.tracksByKey[$0] }
    }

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

    /// One track by its rating key, as `/library/metadata/{key}` answers (#43).
    public func track(ratingKey: String) async throws -> PlexTrack {
        guard let track = fixtures.tracksByKey[ratingKey] else {
            throw PlexError.notFound("/library/metadata/\(ratingKey)")
        }
        return track
    }

    // MARK: Stations (#107)

    /// The four stations Plex makes for a music section, from `hubs.json`.
    public func stations(section: String) async throws -> [PlexStation] {
        guard section == Self.musicSection else {
            throw PlexError.notFound("/hubs/sections/\(section)")
        }
        return fixtures.stations
    }

    /// A station's tracks, made the way its name says from the made-up library, the same on
    /// every run so tests can rely on them: Library Radio shuffles everything, Deep Cuts Radio
    /// plays the albums nobody played, Time Travel Radio one decade, Random Album Radio one album.
    public func tracks(station: PlexStation, count: Int) async throws -> [PlexTrack] {
        guard let number = fixtures.stations.firstIndex(of: station) else {
            throw PlexError.notFound(station.key)
        }
        var random = StationRandom(seed: UInt64(number + 1) &* 0x9E37_79B9_7F4A_7C15)
        let albums = fixtures.albums
        let chosen: [PlexAlbum]
        switch number {
        case 1: chosen = albums.filter { ($0.viewCount ?? 0) == 0 }
        case 2: chosen = albums.filter { ($0.year ?? 0) >= 1990 && ($0.year ?? 0) < 2000 }
        case 3: chosen = albums.isEmpty ? [] : [albums[Int(random.next() % UInt64(albums.count))]]
        default: chosen = albums
        }
        let tracks = chosen.flatMap { fixtures.tracksByAlbum[Fixtures.original($0.ratingKey)] ?? [] }
        // One album plays in its order; a radio shuffles.
        let ordered = number == 3 ? tracks : tracks.shuffled(using: &random)
        return Array(ordered.prefix(max(count, 0)))
    }

    // MARK: Playlists (#127)

    /// The server's two playlists, a plain one and a smart one, from `playlists.json`.
    public func playlists() async throws -> [PlexPlaylist] {
        fixtures.playlists
    }

    /// A playlist's tracks, in its order, from `playlist-items.json`.
    public func tracks(playlist: PlexPlaylist) async throws -> [PlexTrack] {
        guard let keys = fixtures.playlistItems[playlist.ratingKey] else {
            throw PlexError.notFound("/playlists/\(playlist.ratingKey)/items")
        }
        return keys.compactMap { fixtures.tracksByKey[$0] }
    }

    public func cover(_ thumb: String, size: Int) async throws -> Data {
        if let album = fixtures.albumsByThumb[thumb] {
            return try DemoCover(album: album).png(size: size)
        }
        // An artist's photo (#126): a drawing in a palette picked by its key, as for an album
        // without colours. Nothing real stands in for a made-up artist.
        if let artist = fixtures.artistsByThumb[thumb] {
            return try DemoCover(album: PlexAlbum(ratingKey: "artist/" + artist.ratingKey, title: artist.title))
                .png(size: size)
        }
        throw PlexError.notFound(thumb)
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
    let artistsByThumb: [String: PlexArtist]
    let artistsByKey: [String: PlexArtist]
    let albumsByKey: [String: PlexAlbum]
    /// Lyrics by their stream's id (#80).
    let lyrics: [String: String]
    /// Albums' and artists' summaries by rating key (#80).
    let summaries: [String: String]
    let stations: [PlexStation]
    let playlists: [PlexPlaylist]
    /// Each playlist's tracks' rating keys, by the playlist's.
    let playlistItems: [String: [String]]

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
                    updatedAt: album.updatedAt, genres: album.genres, styles: album.styles,
                    moods: album.moods, collections: album.collections, summary: album.summary,
                    ultraBlurColors: album.ultraBlurColors)
            }
        }
        let all = albums + more
        return Fixtures(
            sections: sections, artists: artists, albums: all, tracksByAlbum: tracksByAlbum,
            tracksByKey: tracksByKey, albumsByThumb: albumsByThumb, artistsByThumb: artistsByThumb,
            artistsByKey: artistsByKey, albumsByKey: Self.byKey(all), lyrics: lyrics,
            summaries: summaries, stations: stations, playlists: playlists,
            playlistItems: playlistItems)
    }

    private static func byKey(_ albums: [PlexAlbum]) -> [String: PlexAlbum] {
        Dictionary(albums.map { ($0.ratingKey, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// A copy's original rating key.
    static func original(_ ratingKey: String) -> String {
        ratingKey.split(separator: "~").first.map(String.init) ?? ratingKey
    }

    static func load() throws -> Fixtures {
        let albums: [PlexAlbum] = try decode("albums")
        let tracks: [PlexTrack] = try decode("tracks")
        let artists: [PlexArtist] = try decode("artists")
        let byAlbum = Dictionary(grouping: tracks) { $0.parentRatingKey ?? "" }
            .mapValues { $0.sorted { ($0.parentIndex ?? 1, $0.index ?? 0) < ($1.parentIndex ?? 1, $1.index ?? 0) } }
        return Fixtures(
            sections: try decode("sections"),
            artists: artists,
            albums: albums,
            tracksByAlbum: byAlbum,
            tracksByKey: Dictionary(tracks.map { ($0.ratingKey, $0) }, uniquingKeysWith: { first, _ in first }),
            albumsByThumb: Dictionary(
                albums.compactMap { album in album.thumb.map { ($0, album) } },
                uniquingKeysWith: { first, _ in first }
            ),
            artistsByThumb: Dictionary(
                artists.compactMap { artist in artist.thumb.map { ($0, artist) } },
                uniquingKeysWith: { first, _ in first }
            ),
            artistsByKey: Dictionary(artists.map { ($0.ratingKey, $0) }, uniquingKeysWith: { first, _ in first }),
            albumsByKey: byKey(albums),
            lyrics: try JSONDecoder().decode([String: String].self, from: data("lyrics")),
            summaries: Dictionary(
                (try decode("albums") + decode("artists") as [PlexSummary])
                    .compactMap { item in item.summary.map { (item.ratingKey, $0) } },
                uniquingKeysWith: { first, _ in first }),
            stations: try decodeContainer(PlexHubs.self, "hubs").stations,
            playlists: try decode("playlists"),
            playlistItems: try decodeFile([String: [String]].self, "playlist-items")
        )
    }

    private static func decodeFile<Value: Decodable>(_ type: Value.Type, _ name: String) throws -> Value {
        guard
            let url = Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "DemoLibrary")
        else {
            throw PlexError.notFound("DemoLibrary/\(name).json")
        }
        return try JSONDecoder().decode(Value.self, from: Data(contentsOf: url))
    }

    private static func decodeContainer<Container: Decodable & Sendable>(
        _ type: Container.Type, _ name: String
    ) throws -> Container {
        guard
            let url = Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "DemoLibrary")
        else {
            throw PlexError.notFound("DemoLibrary/\(name).json")
        }
        return try JSONDecoder().decode(PlexResponse<Container>.self, from: Data(contentsOf: url)).mediaContainer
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

/// A small seeded generator (SplitMix64), so the demo's stations shuffle the same way every run.
struct StationRandom: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}
