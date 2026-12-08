import Foundation

// The app's own records of the library (#7). They are separate from Plex's wire types: Plex's
// JSON is decoded into `PlexAlbum` and friends, mapped here once, and only these are saved. A
// change in what Plex sends never changes the cache's format by accident.
//
// Every field but the id and the title is optional when decoding, so a field added later reads as
// empty from an older file instead of failing it (AGENTS.md → Code → Saved data is a promise).

/// An artist, keyed by Plex's rating key.
public struct Artist: Identifiable, Hashable, Codable, Sendable {
    public var id: String
    public var title: String
    /// The name to sort by, as Plex sends it, such as "Beatles, The".
    public var titleSort: String?
    public var thumb: String?
    public var addedAt: Date?
    public var updatedAt: Date?
    // The artist's tags (#126), cached since schema version 3. A list sends few or none; the
    // artist's details fill them in (`LibrarySync.fillDetails`).
    public var genres: [String]
    public var styles: [String]
    public var moods: [String]
    public var countries: [String]
    /// The artist's `updatedAt` when its details were last fetched; `nil` before. Details older
    /// than the artist are fetched again (#126).
    public var detailsUpdatedAt: Date?

    public init(
        id: String, title: String, titleSort: String? = nil, thumb: String? = nil,
        addedAt: Date? = nil, updatedAt: Date? = nil, genres: [String] = [],
        styles: [String] = [], moods: [String] = [], countries: [String] = [],
        detailsUpdatedAt: Date? = nil
    ) {
        self.id = id
        self.title = title
        self.titleSort = titleSort
        self.thumb = thumb
        self.addedAt = addedAt
        self.updatedAt = updatedAt
        self.genres = genres
        self.styles = styles
        self.moods = moods
        self.countries = countries
        self.detailsUpdatedAt = detailsUpdatedAt
    }

    public init(_ plex: PlexArtist) {
        self.init(
            id: plex.ratingKey, title: plex.title, titleSort: plex.titleSort, thumb: plex.thumb,
            addedAt: plex.addedAt.map(Date.init(plexTime:)),
            updatedAt: plex.updatedAt.map(Date.init(plexTime:)), genres: plex.genres.map(\.tag),
            styles: plex.styles.map(\.tag), moods: plex.moods.map(\.tag),
            countries: plex.countries.map(\.tag))
    }

    /// Whether the cached details are older than the artist, or missing.
    public var needsDetails: Bool { detailsUpdatedAt != (updatedAt ?? .distantPast) }

    enum CodingKeys: String, CodingKey {
        case id, title, titleSort, thumb, addedAt, updatedAt
        case genres, styles, moods, countries, detailsUpdatedAt
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        title = try values.decode(String.self, forKey: .title)
        titleSort = try values.decodeIfPresent(String.self, forKey: .titleSort)
        thumb = try values.decodeIfPresent(String.self, forKey: .thumb)
        addedAt = try values.decodeIfPresent(Date.self, forKey: .addedAt)
        updatedAt = try values.decodeIfPresent(Date.self, forKey: .updatedAt)
        genres = try values.decodeIfPresent([String].self, forKey: .genres) ?? []
        styles = try values.decodeIfPresent([String].self, forKey: .styles) ?? []
        moods = try values.decodeIfPresent([String].self, forKey: .moods) ?? []
        countries = try values.decodeIfPresent([String].self, forKey: .countries) ?? []
        detailsUpdatedAt = try values.decodeIfPresent(Date.self, forKey: .detailsUpdatedAt)
    }
}

/// The four corner colours Plex computes for a cover, as six-digit hex without `#`.
public struct CoverColors: Hashable, Codable, Sendable {
    public var topLeft: String
    public var topRight: String
    public var bottomRight: String
    public var bottomLeft: String

    public init(topLeft: String, topRight: String, bottomRight: String, bottomLeft: String) {
        self.topLeft = topLeft
        self.topRight = topRight
        self.bottomRight = bottomRight
        self.bottomLeft = bottomLeft
    }

    public init(_ plex: PlexUltraBlurColors) {
        self.init(
            topLeft: plex.topLeft, topRight: plex.topRight, bottomRight: plex.bottomRight,
            bottomLeft: plex.bottomLeft)
    }
}

/// An album: one record on the shelf, keyed by Plex's rating key.
public struct Album: Identifiable, Hashable, Codable, Sendable {
    public var id: String
    public var title: String
    public var titleSort: String?
    /// The album artist's rating key.
    public var artistID: String?
    /// The album artist, or "Various Artists" for a compilation.
    public var artistName: String?
    public var year: Int?
    /// The release date as Plex sends it, `YYYY-MM-DD`.
    public var releaseDate: String?
    /// The record label.
    public var label: String?
    /// The cover's path on the server.
    public var thumb: String?
    public var trackCount: Int?
    public var playCount: Int
    public var lastPlayedAt: Date?
    /// 0–10, twice the stars; `nil` when unrated.
    public var rating: Double?
    public var addedAt: Date?
    public var updatedAt: Date?
    public var genres: [String]
    /// Plex's styles, which narrow a genre (#107). Cached since schema version 2; a cache from
    /// version 1 reads as none until the albums load again (`LibraryFileFormat`).
    public var styles: [String]
    /// Plex's moods, such as "Melancholy", for grouping (#126) and smart playlists (#127).
    /// Filled by the lists and the details; schema version 3 loads them for older caches.
    public var moods: [String]
    /// The collections the server's owner put the album in (#126). Cached since version 3.
    public var collections: [String]
    public var coverColors: CoverColors?
    /// The album's `updatedAt` when its details were last fetched; `nil` before. Until then the
    /// tags are what the list sent, which may be only the first few (#126).
    public var detailsUpdatedAt: Date?

    public init(
        id: String, title: String, titleSort: String? = nil, artistID: String? = nil,
        artistName: String? = nil, year: Int? = nil, releaseDate: String? = nil,
        label: String? = nil, thumb: String? = nil, trackCount: Int? = nil, playCount: Int = 0,
        lastPlayedAt: Date? = nil, rating: Double? = nil, addedAt: Date? = nil,
        updatedAt: Date? = nil, genres: [String] = [], styles: [String] = [],
        moods: [String] = [], collections: [String] = [], coverColors: CoverColors? = nil,
        detailsUpdatedAt: Date? = nil
    ) {
        self.id = id
        self.title = title
        self.titleSort = titleSort
        self.artistID = artistID
        self.artistName = artistName
        self.year = year
        self.releaseDate = releaseDate
        self.label = label
        self.thumb = thumb
        self.trackCount = trackCount
        self.playCount = playCount
        self.lastPlayedAt = lastPlayedAt
        self.rating = rating
        self.addedAt = addedAt
        self.updatedAt = updatedAt
        self.genres = genres
        self.styles = styles
        self.moods = moods
        self.collections = collections
        self.coverColors = coverColors
        self.detailsUpdatedAt = detailsUpdatedAt
    }

    public init(_ plex: PlexAlbum) {
        self.init(
            id: plex.ratingKey, title: plex.title, titleSort: plex.titleSort,
            artistID: plex.parentRatingKey, artistName: plex.parentTitle, year: plex.year,
            releaseDate: plex.originallyAvailableAt, label: plex.studio, thumb: plex.thumb,
            trackCount: plex.leafCount, playCount: plex.viewCount ?? 0,
            lastPlayedAt: plex.lastViewedAt.map(Date.init(plexTime:)), rating: plex.userRating,
            addedAt: plex.addedAt.map(Date.init(plexTime:)),
            updatedAt: plex.updatedAt.map(Date.init(plexTime:)), genres: plex.genres.map(\.tag),
            styles: plex.styles.map(\.tag), moods: plex.moods.map(\.tag),
            collections: plex.collections.map(\.tag),
            coverColors: plex.ultraBlurColors.map(CoverColors.init))
    }

    /// Whether the cached details are older than the album, or missing.
    public var needsDetails: Bool { detailsUpdatedAt != (updatedAt ?? .distantPast) }

    enum CodingKeys: String, CodingKey {
        case id, title, titleSort, artistID, artistName, year, releaseDate, label, thumb
        case trackCount, playCount, lastPlayedAt, rating, addedAt, updatedAt, genres, styles, coverColors
        case moods, collections, detailsUpdatedAt
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        title = try values.decode(String.self, forKey: .title)
        titleSort = try values.decodeIfPresent(String.self, forKey: .titleSort)
        artistID = try values.decodeIfPresent(String.self, forKey: .artistID)
        artistName = try values.decodeIfPresent(String.self, forKey: .artistName)
        year = try values.decodeIfPresent(Int.self, forKey: .year)
        releaseDate = try values.decodeIfPresent(String.self, forKey: .releaseDate)
        label = try values.decodeIfPresent(String.self, forKey: .label)
        thumb = try values.decodeIfPresent(String.self, forKey: .thumb)
        trackCount = try values.decodeIfPresent(Int.self, forKey: .trackCount)
        playCount = try values.decodeIfPresent(Int.self, forKey: .playCount) ?? 0
        lastPlayedAt = try values.decodeIfPresent(Date.self, forKey: .lastPlayedAt)
        rating = try values.decodeIfPresent(Double.self, forKey: .rating)
        addedAt = try values.decodeIfPresent(Date.self, forKey: .addedAt)
        updatedAt = try values.decodeIfPresent(Date.self, forKey: .updatedAt)
        genres = try values.decodeIfPresent([String].self, forKey: .genres) ?? []
        styles = try values.decodeIfPresent([String].self, forKey: .styles) ?? []
        moods = try values.decodeIfPresent([String].self, forKey: .moods) ?? []
        collections = try values.decodeIfPresent([String].self, forKey: .collections) ?? []
        coverColors = try values.decodeIfPresent(CoverColors.self, forKey: .coverColors)
        detailsUpdatedAt = try values.decodeIfPresent(Date.self, forKey: .detailsUpdatedAt)
    }
}

/// A track, keyed by Plex's rating key.
public struct Track: Identifiable, Hashable, Codable, Sendable {
    public var id: String
    public var albumID: String?
    public var title: String
    public var discNumber: Int?
    public var trackNumber: Int?
    /// The track's own artist, or else the album's.
    public var artistName: String?
    /// In seconds.
    public var duration: Double?
    public var playCount: Int
    /// 0–10, twice the stars; `nil` when unrated.
    public var rating: Double?
    public var addedAt: Date?
    public var updatedAt: Date?
    /// The path of the first file to stream (`Part.key`).
    public var streamPath: String?
    public var codec: String?
    public var container: String?
    /// In kbps.
    public var bitrate: Int?

    public init(
        id: String, albumID: String? = nil, title: String, discNumber: Int? = nil,
        trackNumber: Int? = nil, artistName: String? = nil, duration: Double? = nil,
        playCount: Int = 0, rating: Double? = nil, addedAt: Date? = nil, updatedAt: Date? = nil,
        streamPath: String? = nil, codec: String? = nil, container: String? = nil,
        bitrate: Int? = nil
    ) {
        self.id = id
        self.albumID = albumID
        self.title = title
        self.discNumber = discNumber
        self.trackNumber = trackNumber
        self.artistName = artistName
        self.duration = duration
        self.playCount = playCount
        self.rating = rating
        self.addedAt = addedAt
        self.updatedAt = updatedAt
        self.streamPath = streamPath
        self.codec = codec
        self.container = container
        self.bitrate = bitrate
    }

    public init(_ plex: PlexTrack) {
        let media = plex.media.first
        self.init(
            id: plex.ratingKey, albumID: plex.parentRatingKey, title: plex.title,
            discNumber: plex.parentIndex, trackNumber: plex.index, artistName: plex.artist,
            duration: plex.duration.map { Double($0) / 1000 }, playCount: plex.viewCount ?? 0,
            rating: plex.userRating, addedAt: plex.addedAt.map(Date.init(plexTime:)),
            updatedAt: plex.updatedAt.map(Date.init(plexTime:)),
            streamPath: media?.parts.first?.key, codec: media?.audioCodec,
            container: media?.container, bitrate: media?.bitrate)
    }

    enum CodingKeys: String, CodingKey {
        case id, albumID, title, discNumber, trackNumber, artistName, duration, playCount, rating
        case addedAt, updatedAt, streamPath, codec, container, bitrate
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        albumID = try values.decodeIfPresent(String.self, forKey: .albumID)
        title = try values.decode(String.self, forKey: .title)
        discNumber = try values.decodeIfPresent(Int.self, forKey: .discNumber)
        trackNumber = try values.decodeIfPresent(Int.self, forKey: .trackNumber)
        artistName = try values.decodeIfPresent(String.self, forKey: .artistName)
        duration = try values.decodeIfPresent(Double.self, forKey: .duration)
        playCount = try values.decodeIfPresent(Int.self, forKey: .playCount) ?? 0
        rating = try values.decodeIfPresent(Double.self, forKey: .rating)
        addedAt = try values.decodeIfPresent(Date.self, forKey: .addedAt)
        updatedAt = try values.decodeIfPresent(Date.self, forKey: .updatedAt)
        streamPath = try values.decodeIfPresent(String.self, forKey: .streamPath)
        codec = try values.decodeIfPresent(String.self, forKey: .codec)
        container = try values.decodeIfPresent(String.self, forKey: .container)
        bitrate = try values.decodeIfPresent(Int.self, forKey: .bitrate)
    }
}

extension Date {
    /// A time as Plex sends it: whole seconds since 1970.
    init(plexTime: Int) {
        self.init(timeIntervalSince1970: TimeInterval(plexTime))
    }

    /// This time as Plex's whole seconds since 1970.
    var plexTime: Int { Int(timeIntervalSince1970) }
}
