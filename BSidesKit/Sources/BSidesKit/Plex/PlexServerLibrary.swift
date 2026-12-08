import Foundation

/// One Plex server's music over HTTP (#47).
///
/// Every request goes through `PlexServerConnection`, so it carries the server's own token as the
/// `X-Plex-Token` header (never in a URL, where logs and errors could show it), asks for JSON, and
/// moves to another connection when the current one stops answering. A server that is starting up
/// throws `PlexError.serverStartingUp` (#6).
///
/// Endpoints and parameters follow docs/research.md → Plex API; none has been checked against a
/// real server yet.
public struct PlexServerLibrary: PlexLibrary {
    public let connection: PlexServerConnection

    /// How many rating keys one sweep request asks for: the answers carry only the key, so pages
    /// can be large.
    static let keyPageSize = 1000
    /// How many rating keys one `/library/metadata/{key,key,…}` request names, to keep URLs short.
    static let metadataBatchSize = 100
    /// The order every list is paged in: when the item was added. A list paged by title shifts
    /// when an album is renamed mid-load, and a resumed load's offsets then skip or repeat items;
    /// `addedAt` only grows (#47, from #7's notes). Plex documents `addedAt` as a sort field but
    /// not `ratingKey`, and a field it rejects would fail every list, so ties between albums added
    /// in one scan aren't broken here: the deletion sweep fetches anything a page boundary skipped.
    static let stableSort = "addedAt"

    public init(connection: PlexServerConnection) {
        self.connection = connection
    }

    // MARK: PlexLibrary

    public func sections() async throws -> [PlexSection] {
        try await decode(PlexPage<PlexSection>.self, from: "library/sections").items
    }

    public func artists(section: String, start: Int, size: Int) async throws -> PlexPage<PlexArtist> {
        try await page(section: section, kind: .artist, filters: [], start: start, size: size)
    }

    public func albums(section: String, start: Int, size: Int) async throws -> PlexPage<PlexAlbum> {
        try await page(section: section, kind: .album, filters: [], start: start, size: size)
    }

    public func tracks(album ratingKey: String) async throws -> [PlexTrack] {
        let tracks = try await decode(
            PlexPage<PlexTrack>.self, from: "library/metadata/\(ratingKey)/children"
        ).items
        // Plex sends them in order already; sorting keeps the promise if a server doesn't.
        // `sorted` is stable, so tracks without numbers keep the server's order.
        return tracks.sorted {
            ($0.parentIndex ?? 0, $0.index ?? 0) < ($1.parentIndex ?? 0, $1.index ?? 0)
        }
    }

    /// A lyrics stream's text (#80): `/library/streams/{id}`, Plex's "Get a stream", which
    /// serves a sidecar's file as it is (LRC or plain text); if the server won't (a 404 or 501
    /// for lyrics it holds itself, such as LyricFind's), the same path with `format=xml`, as
    /// Plexamp asks (docs/research.md → Plex API → Lyrics). `Lyrics.parse` reads either.
    public func lyrics(stream id: Int) async throws -> String? {
        let path = "library/streams/\(id)"
        let data: Data
        do {
            data = try await connection.data(for: path, headers: ["Accept": "*/*"])
        } catch PlexError.serverUnreachable {
            throw PlexError.serverUnreachable
        } catch PlexError.unauthorized {
            throw PlexError.unauthorized
        } catch {
            data = try await connection.data(
                for: path, query: [URLQueryItem(name: "format", value: "xml")],
                headers: ["Accept": "application/xml"])
        }
        return String(decoding: data, as: UTF8.self)
    }

    /// The summary Plex keeps for an album or an artist (#80: the About tab), from
    /// `/library/metadata/{key}`; `nil` when it has none.
    public func summary(ratingKey: String) async throws -> String? {
        try await decode(PlexPage<PlexSummary>.self, from: "library/metadata/\(ratingKey)")
            .items.first?.summary
    }

    /// One track by its rating key, `/library/metadata/{key}`, for a queue restored at launch
    /// whose tracks the app hasn't listed yet (#43).
    public func track(ratingKey: String) async throws -> PlexTrack {
        let path = "library/metadata/\(ratingKey)"
        guard let track = try await decode(PlexPage<PlexTrack>.self, from: path).items.first else {
            throw PlexError.notFound(path)
        }
        return track
    }

    /// The track's loudness, `samples` levels in decibels spread evenly over it, for the
    /// seekprint (#79); `nil` when the server hasn't analysed it.
    ///
    /// Two requests: the track, `/library/metadata/{key}`, for its audio stream's id (an album's
    /// track list doesn't always carry its streams), then `/library/streams/{id}/levels` with
    /// `subsample`. A server answers 404 for a track its loudness analysis hasn't reached yet
    /// (docs/research.md → Plex API → Loudness levels).
    public func levels(track ratingKey: String, samples: Int) async throws -> [Double]? {
        guard let stream = try await track(ratingKey: ratingKey).media.first?.parts.first?.audioStream
        else { return nil }
        let data: Data
        do {
            data = try await connection.data(
                for: "library/streams/\(stream.id)/levels",
                query: [URLQueryItem(name: "subsample", value: String(max(samples, 1)))])
        } catch PlexError.notFound {
            return nil
        }
        let levels: PlexLevels
        do {
            levels = try JSONDecoder().decode(PlexResponse<PlexLevels>.self, from: data).mediaContainer
        } catch {
            throw PlexError.invalidResponse
        }
        return levels.values.isEmpty ? nil : levels.values
    }

    /// The cover through the server's image transcoder, scaled to fill `size` × `size`
    /// (`minSize=1`) and enlarged when the original is smaller (`upscale=1`), as docs/research.md
    /// → Plex API → Covers describes.
    public func cover(_ thumb: String, size: Int) async throws -> Data {
        try await connection.data(
            for: "photo/:/transcode",
            query: [
                URLQueryItem(name: "url", value: thumb),
                URLQueryItem(name: "width", value: String(size)),
                URLQueryItem(name: "height", value: String(size)),
                URLQueryItem(name: "minSize", value: "1"),
                URLQueryItem(name: "upscale", value: "1"),
            ],
            headers: ["Accept": "image/*"])
    }

    // MARK: Incremental refresh (#7)

    public func artists(
        section: String, updatedSince: Int, start: Int, size: Int
    ) async throws -> PlexPage<PlexArtist> {
        try await page(
            section: section, kind: .artist, filters: Self.updated(since: updatedSince),
            start: start, size: size)
    }

    public func albums(
        section: String, updatedSince: Int, start: Int, size: Int
    ) async throws -> PlexPage<PlexAlbum> {
        try await page(
            section: section, kind: .album, filters: Self.updated(since: updatedSince),
            start: start, size: size)
    }

    public func ratingKeys(section: String, kind: PlexItemKind) async throws -> [String] {
        var keys: [String] = []
        var start = 0
        while true {
            let page: PlexPage<RatingKeyOnly> = try await page(
                section: section, kind: kind,
                filters: [
                    // Ask for the key alone and none of the tags: the sweep lists every item,
                    // so a full answer would be most of the library again. Plex treats these as
                    // requests, not guarantees (docs/research.md → Plex API → Paging).
                    URLQueryItem(name: "includeFields", value: "ratingKey"),
                    URLQueryItem(name: "excludeElements", value: "Genre,Style,Mood,Image,Country"),
                ],
                start: start, size: Self.keyPageSize)
            keys += page.items.map(\.ratingKey)
            guard page.hasMore, !page.items.isEmpty else { return keys }
            start = page.offset + page.items.count
        }
    }

    public func artists(section: String, ratingKeys: [String]) async throws -> [PlexArtist] {
        try await metadata(ratingKeys)
    }

    public func albums(section: String, ratingKeys: [String]) async throws -> [PlexAlbum] {
        try await metadata(ratingKeys)
    }

    public func tracks(ratingKeys: [String]) async throws -> [PlexTrack] {
        try await metadata(ratingKeys)
    }

    // MARK: Stations (#107)

    public func stations(section: String) async throws -> [PlexStation] {
        try await decode(
            PlexHubs.self, from: "hubs/sections/\(section)",
            query: [URLQueryItem(name: "includeStations", value: "1")]
        ).stations
    }

    /// The station's play queue. The server makes the queue (a radio station is a recipe, not a
    /// list), and its first answer holds only a few tracks, about 20 in another client's tests,
    /// so a second request asks for a window of `count` when the queue has more
    /// (docs/research.md → Plex API → Stations).
    public func tracks(station: PlexStation, count: Int) async throws -> [PlexTrack] {
        let uri = "server://\(connection.server.clientIdentifier)/\(Self.libraryProvider)\(station.key)"
        let created = try await decode(
            PlexPlayQueue.self, from: "playQueues", method: "POST",
            query: [
                URLQueryItem(name: "type", value: "audio"),
                URLQueryItem(name: "uri", value: uri),
            ])
        guard let id = created.id, (created.totalCount ?? 0) > created.tracks.count,
            created.tracks.count < count
        else { return Array(created.tracks.prefix(count)) }
        let window = try await decode(
            PlexPlayQueue.self, from: "playQueues/\(id)",
            query: [URLQueryItem(name: "window", value: String(count))])
        return Array((window.tracks.count > created.tracks.count ? window.tracks : created.tracks).prefix(count))
    }

    // MARK: Playlists (#127)

    /// How many of a playlist's items one request asks for.
    static let playlistPageSize = 500

    /// The server's music playlists, plain and smart: `GET /playlists?playlistType=audio`
    /// (docs/research.md → Plex API → Playlists). Read only; B-Sides never writes one.
    public func playlists() async throws -> [PlexPlaylist] {
        try await decode(
            PlexPage<PlexPlaylist>.self, from: "playlists",
            query: [URLQueryItem(name: "playlistType", value: "audio")]
        ).items
    }

    /// A playlist's tracks, `GET /playlists/{id}/items`, page by page with Plex's
    /// `X-Plex-Container-Start` and `-Size`, as the library lists are paged. A smart playlist's
    /// items are worked out by the server when asked.
    public func tracks(playlist: PlexPlaylist) async throws -> [PlexTrack] {
        var tracks: [PlexTrack] = []
        var start = 0
        while true {
            try Task.checkCancellation()
            let page = try await decode(
                PlexPage<PlexTrack>.self, from: "playlists/\(playlist.ratingKey)/items",
                headers: [
                    "X-Plex-Container-Start": String(start),
                    "X-Plex-Container-Size": String(Self.playlistPageSize),
                ])
            tracks += page.items
            guard page.hasMore, !page.items.isEmpty else { return tracks }
            start = page.offset + page.items.count
        }
    }

    /// The provider every library item's URI names (docs/research.md → Plex API → Stations).
    static let libraryProvider = "com.plexapp.plugins.library"

    // MARK: Requests

    /// `/library/streams/{id}/levels`: `{"MediaContainer":{"size":128,"totalSamples":"1935",
    /// "Level":[{"v":-20.1},…]}}`. Some servers send `v` as a string; an unreadable level is
    /// left out rather than failing the whole seekprint.
    struct PlexLevels: Decodable, Sendable {
        let values: [Double]

        enum CodingKeys: String, CodingKey { case level = "Level" }

        struct Level: Decodable, Sendable {
            let v: Double?

            enum CodingKeys: String, CodingKey { case v }

            init(from decoder: any Decoder) throws {
                let values = try decoder.container(keyedBy: CodingKeys.self)
                if let number = try? values.decodeIfPresent(Double.self, forKey: .v) {
                    v = number
                } else {
                    let text = try? values.decodeIfPresent(String.self, forKey: .v)
                    v = text.flatMap { Double($0) }
                }
            }
        }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let levels = try container.decodeIfPresent([Level].self, forKey: .level) ?? []
            values = levels.compactMap(\.v).filter(\.isFinite)
        }
    }

    /// Only the key, for the sweep.
    struct RatingKeyOnly: Decodable, Sendable {
        let ratingKey: String
    }

    /// `updatedAt>>=` finds what changed since `since`. The cache means "at or after", and Plex's
    /// docs call `>>=` "after", which may be strict, so it asks from one second earlier: an extra
    /// second of items costs nothing, a missed one stays stale until the next sweep (#7's notes).
    static func updated(since: Int) -> [URLQueryItem] {
        [URLQueryItem(name: "updatedAt>>", value: String(since - 1))]
    }

    /// One page of a section's artists or albums, in the stable order, with the page in Plex's
    /// `X-Plex-Container-Start` and `-Size` headers.
    private func page<Item: Decodable & Sendable>(
        section: String, kind: PlexItemKind, filters: [URLQueryItem], start: Int, size: Int
    ) async throws -> PlexPage<Item> {
        try await decode(
            PlexPage<Item>.self,
            from: "library/sections/\(section)/all",
            query: [
                URLQueryItem(name: "type", value: String(kind.rawValue)),
                URLQueryItem(name: "sort", value: Self.stableSort),
            ] + filters,
            headers: [
                "X-Plex-Container-Start": String(max(start, 0)),
                "X-Plex-Container-Size": String(max(size, 0)),
            ])
    }

    /// The items with these keys, in batches. Unknown keys are left out: Plex skips them, and
    /// answers 404 when it knows none of a batch.
    private func metadata<Item: Decodable & Sendable>(_ ratingKeys: [String]) async throws -> [Item] {
        var items: [Item] = []
        for batchStart in stride(from: 0, to: ratingKeys.count, by: Self.metadataBatchSize) {
            let batch = ratingKeys[batchStart..<min(batchStart + Self.metadataBatchSize, ratingKeys.count)]
            let path = "library/metadata/" + batch.joined(separator: ",")
            do {
                items += try await decode(PlexPage<Item>.self, from: path).items
            } catch PlexError.notFound {
                continue
            }
        }
        return items
    }

    private func decode<Container: Decodable & Sendable>(
        _ type: Container.Type, from path: String, method: String = "GET", query: [URLQueryItem] = [],
        headers: [String: String] = [:]
    ) async throws -> Container {
        let data = try await connection.data(for: path, method: method, query: query, headers: headers)
        do {
            return try JSONDecoder().decode(PlexResponse<Container>.self, from: data).mediaContainer
        } catch {
            throw PlexError.invalidResponse
        }
    }
}
