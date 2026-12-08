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

    // Incremental refresh (#7). Each of these has a default below that pages through the whole
    // list and filters on the device, so every conformer works; the HTTP client overrides them
    // with the server-side filters (docs/research.md → Plex API → incremental change detection).

    /// A page of the artists updated at or after `updatedSince` (Plex's epoch seconds).
    /// Plex: `/library/sections/{id}/all?type=8&updatedAt>>=…`.
    func artists(
        section: String, updatedSince: Int, start: Int, size: Int
    ) async throws -> PlexPage<PlexArtist>

    /// A page of the albums updated at or after `updatedSince` (Plex's epoch seconds).
    /// Plex: `/library/sections/{id}/all?type=9&updatedAt>>=…`.
    func albums(
        section: String, updatedSince: Int, start: Int, size: Int
    ) async throws -> PlexPage<PlexAlbum>

    /// Every rating key of one kind in the section, for the sweep that finds deletions: a filter
    /// on `updatedAt` can't report what was removed. Plex: `…/all?type=9&includeFields=ratingKey`.
    func ratingKeys(section: String, kind: PlexItemKind) async throws -> [String]

    /// The artists with these rating keys; unknown keys are left out.
    /// Plex: `/library/metadata/{key,key,…}`.
    func artists(section: String, ratingKeys: [String]) async throws -> [PlexArtist]

    /// The albums with these rating keys; unknown keys are left out.
    /// Plex: `/library/metadata/{key,key,…}`.
    func albums(section: String, ratingKeys: [String]) async throws -> [PlexAlbum]

    /// The tracks with these rating keys, from any album, in one request (#81: queued tracks'
    /// titles after a relaunch); unknown keys are left out. Plex: `/library/metadata/{key,key,…}`.
    func tracks(ratingKeys: [String]) async throws -> [PlexTrack]

    // Stations (#107; docs/research.md → Plex API → Stations). The defaults below have none, so
    // a library that can't make radio shows no Stations at all.

    /// The section's radio stations, such as Library Radio.
    /// Plex: `/hubs/sections/{id}?includeStations=1`, the hub `music.stations`.
    func stations(section: String) async throws -> [PlexStation]

    /// Up to about `count` tracks of `station`, in the order to play them.
    /// Plex: `POST /playQueues?type=audio&uri=server://{machine}/com.plexapp.plugins.library{key}`,
    /// then `GET /playQueues/{id}?window=…` for more than the first answer holds.
    func tracks(station: PlexStation, count: Int) async throws -> [PlexTrack]

    // Playlists (#127; docs/research.md → Plex API → Playlists): read only. The defaults have
    // none, so a library without playlists lists none.

    /// The server's music playlists, plain and smart. Plex: `/playlists?playlistType=audio`.
    func playlists() async throws -> [PlexPlaylist]

    /// A playlist's tracks, in its order; Plex works a smart one out when asked.
    /// Plex: `/playlists/{id}/items`, paged.
    func tracks(playlist: PlexPlaylist) async throws -> [PlexTrack]
}

/// The kinds of item the library lists, with Plex's numeric `type`.
public enum PlexItemKind: Int, Sendable, CaseIterable {
    case artist = 8
    case album = 9
}

extension PlexLibrary {
    /// The page size the defaults below use to walk a whole list.
    private var sweepPageSize: Int { 500 }

    public func artists(
        section: String, updatedSince: Int, start: Int, size: Int
    ) async throws -> PlexPage<PlexArtist> {
        let all = try await allPages { try await artists(section: section, start: $0, size: $1) }
        return Self.page(of: all.filter { ($0.updatedAt ?? 0) >= updatedSince }, start: start, size: size)
    }

    public func albums(
        section: String, updatedSince: Int, start: Int, size: Int
    ) async throws -> PlexPage<PlexAlbum> {
        let all = try await allPages { try await albums(section: section, start: $0, size: $1) }
        return Self.page(of: all.filter { ($0.updatedAt ?? 0) >= updatedSince }, start: start, size: size)
    }

    public func ratingKeys(section: String, kind: PlexItemKind) async throws -> [String] {
        switch kind {
        case .artist:
            try await allPages { try await artists(section: section, start: $0, size: $1) }
                .map(\.ratingKey)
        case .album:
            try await allPages { try await albums(section: section, start: $0, size: $1) }
                .map(\.ratingKey)
        }
    }

    public func artists(section: String, ratingKeys: [String]) async throws -> [PlexArtist] {
        let wanted = Set(ratingKeys)
        return try await allPages { try await artists(section: section, start: $0, size: $1) }
            .filter { wanted.contains($0.ratingKey) }
    }

    /// None by default: a library that can't look tracks up by key leaves them unknown.
    public func tracks(ratingKeys: [String]) async throws -> [PlexTrack] {
        []
    }

    public func albums(section: String, ratingKeys: [String]) async throws -> [PlexAlbum] {
        let wanted = Set(ratingKeys)
        return try await allPages { try await albums(section: section, start: $0, size: $1) }
            .filter { wanted.contains($0.ratingKey) }
    }

    public func stations(section: String) async throws -> [PlexStation] { [] }

    public func tracks(station: PlexStation, count: Int) async throws -> [PlexTrack] {
        throw PlexError.notFound(station.key)
    }

    public func playlists() async throws -> [PlexPlaylist] { [] }

    public func tracks(playlist: PlexPlaylist) async throws -> [PlexTrack] {
        throw PlexError.notFound("/playlists/\(playlist.ratingKey)/items")
    }

    /// Every item of a paged list, paging on what the server reports, not on the size asked.
    private func allPages<Item>(
        _ fetch: (_ start: Int, _ size: Int) async throws -> PlexPage<Item>
    ) async throws -> [Item] {
        var items: [Item] = []
        var start = 0
        while true {
            let page = try await fetch(start, sweepPageSize)
            items += page.items
            guard page.hasMore, !page.items.isEmpty else { return items }
            start = page.offset + page.items.count
        }
    }

    /// One page of an already filtered list, as a server would page it.
    static func page<Item>(of items: [Item], start: Int, size: Int) -> PlexPage<Item> {
        let lower = min(max(start, 0), items.count)
        let upper = lower + min(max(size, 0), items.count - lower)
        return PlexPage(items: Array(items[lower..<upper]), offset: lower, totalSize: items.count)
    }
}
