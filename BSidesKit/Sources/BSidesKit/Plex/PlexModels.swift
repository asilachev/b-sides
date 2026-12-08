import Foundation

// Plex Media Server's JSON, as B-Sides reads it (docs/research.md → Plex API). Only the fields the
// app uses are decoded; Plex sends many more. Everything optional in Plex is optional here: a
// missing year or play count is normal, not an error.

/// Plex wraps every answer in a `MediaContainer`.
public struct PlexResponse<Container: Decodable & Sendable>: Decodable, Sendable {
    public let mediaContainer: Container

    enum CodingKeys: String, CodingKey {
        case mediaContainer = "MediaContainer"
    }
}

/// A page of items. Plex may send fewer items than asked, or all of them, so callers page on
/// `offset + items.count < totalSize`, never on the size they asked for.
public struct PlexPage<Item: Decodable & Sendable>: Decodable, Sendable {
    public let items: [Item]
    /// Where this page starts in the whole list.
    public let offset: Int
    /// How many items the whole list has.
    public let totalSize: Int

    public init(items: [Item], offset: Int, totalSize: Int) {
        self.items = items
        self.offset = offset
        self.totalSize = totalSize
    }

    /// Whether more items follow this page.
    public var hasMore: Bool { offset + items.count < totalSize }

    enum CodingKeys: String, CodingKey {
        case metadata = "Metadata"
        case directory = "Directory"
        case offset, size, totalSize
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // Sections come as `Directory`, artists, albums and tracks as `Metadata`; an empty list
        // may leave the key out altogether.
        items =
            try container.decodeIfPresent([Item].self, forKey: .metadata)
            ?? container.decodeIfPresent([Item].self, forKey: .directory)
            ?? []
        offset = try container.decodeIfPresent(Int.self, forKey: .offset) ?? 0
        totalSize =
            try container.decodeIfPresent(Int.self, forKey: .totalSize)
            ?? container.decodeIfPresent(Int.self, forKey: .size)
            ?? items.count
    }
}

/// A library section; music sections have the type `artist`.
public struct PlexSection: Decodable, Hashable, Sendable {
    public let key: String
    public let type: String
    public let title: String
    public let updatedAt: Int?
    public let scannedAt: Int?

    public var isMusic: Bool { type == "artist" }
}

/// A genre, style or mood.
public struct PlexTag: Decodable, Hashable, Sendable {
    public let tag: String

    public init(tag: String) {
        self.tag = tag
    }

    /// The tags under `key`, leaving out any that doesn't read: tags are extras, and one odd
    /// element shouldn't lose the item it's on (#126).
    static func list<Key: CodingKey>(_ container: KeyedDecodingContainer<Key>, _ key: Key) -> [PlexTag] {
        let lenient = (try? container.decodeIfPresent([Lenient].self, forKey: key)) ?? nil
        return lenient?.compactMap(\.tag) ?? []
    }

    private struct Lenient: Decodable {
        let tag: PlexTag?

        init(from decoder: any Decoder) throws {
            tag = try? PlexTag(from: decoder)
        }
    }
}

/// The four corner colours Plex computes for a cover, as six-digit hex without `#`.
public struct PlexUltraBlurColors: Decodable, Hashable, Sendable {
    public let topLeft: String
    public let topRight: String
    public let bottomRight: String
    public let bottomLeft: String

    public init(topLeft: String, topRight: String, bottomRight: String, bottomLeft: String) {
        self.topLeft = topLeft
        self.topRight = topRight
        self.bottomRight = bottomRight
        self.bottomLeft = bottomLeft
    }

    enum CodingKeys: String, CodingKey {
        case topLeft, topRight, bottomRight, bottomLeft
    }

    /// Plex sends the colours as an object, and in some answers as a list of one object.
    public init(from decoder: any Decoder) throws {
        if var list = try? decoder.unkeyedContainer() {
            self = try list.decode(PlexUltraBlurColors.self)
            return
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        topLeft = try container.decode(String.self, forKey: .topLeft)
        topRight = try container.decode(String.self, forKey: .topRight)
        bottomRight = try container.decode(String.self, forKey: .bottomRight)
        bottomLeft = try container.decode(String.self, forKey: .bottomLeft)
    }
}

/// An artist. `ratingKey` is an opaque string, even when it looks like a number.
///
/// A section's list sends the name and the photo; the artist's own metadata,
/// `/library/metadata/{key}`, adds the biography (`summary`), every tag, and the artists Plex
/// finds similar (#126; docs/research.md → Plex API → Artist and album details).
public struct PlexArtist: Decodable, Hashable, Sendable {
    public let ratingKey: String
    public let title: String
    public let titleSort: String?
    /// The artist's photo.
    public let thumb: String?
    public let addedAt: Int?
    public let updatedAt: Int?
    /// The biography.
    public let summary: String?
    public let genres: [PlexTag]
    public let styles: [PlexTag]
    public let moods: [PlexTag]
    public let countries: [PlexTag]
    /// Artists Plex's music agent calls similar, by name; they may not be in the library.
    public let similar: [PlexTag]

    enum CodingKeys: String, CodingKey {
        case ratingKey, title, titleSort, thumb, addedAt, updatedAt, summary
        case genres = "Genre"
        case styles = "Style"
        case moods = "Mood"
        case countries = "Country"
        case similar = "Similar"
    }

    /// For fakes and tests; the app gets artists by decoding Plex's JSON.
    public init(
        ratingKey: String, title: String, titleSort: String? = nil, thumb: String? = nil,
        addedAt: Int? = nil, updatedAt: Int? = nil, summary: String? = nil,
        genres: [PlexTag] = [], styles: [PlexTag] = [], moods: [PlexTag] = [],
        countries: [PlexTag] = [], similar: [PlexTag] = []
    ) {
        self.ratingKey = ratingKey
        self.title = title
        self.titleSort = titleSort
        self.thumb = thumb
        self.addedAt = addedAt
        self.updatedAt = updatedAt
        self.summary = summary
        self.genres = genres
        self.styles = styles
        self.moods = moods
        self.countries = countries
        self.similar = similar
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        ratingKey = try container.decode(String.self, forKey: .ratingKey)
        title = try container.decode(String.self, forKey: .title)
        titleSort = try container.decodeIfPresent(String.self, forKey: .titleSort)
        thumb = try container.decodeIfPresent(String.self, forKey: .thumb)
        addedAt = try container.decodeIfPresent(Int.self, forKey: .addedAt)
        updatedAt = try container.decodeIfPresent(Int.self, forKey: .updatedAt)
        summary = try? container.decodeIfPresent(String.self, forKey: .summary)
        genres = PlexTag.list(container, .genres)
        styles = PlexTag.list(container, .styles)
        moods = PlexTag.list(container, .moods)
        countries = PlexTag.list(container, .countries)
        similar = PlexTag.list(container, .similar)
    }
}

/// An album. Its cover is `thumb`; `art` is often the artist's background.
public struct PlexAlbum: Decodable, Hashable, Sendable {
    public let ratingKey: String
    public let title: String
    public let titleSort: String?
    public let parentRatingKey: String?
    /// The album artist, or "Various Artists" for a compilation.
    public let parentTitle: String?
    public let year: Int?
    public let originallyAvailableAt: String?
    public let studio: String?
    public let thumb: String?
    public let leafCount: Int?
    public let viewCount: Int?
    public let lastViewedAt: Int?
    /// 0–10, twice the stars; missing when unrated.
    public let userRating: Double?
    public let addedAt: Int?
    public let updatedAt: Int?
    public let genres: [PlexTag]
    /// Plex's styles, which narrow a genre ("Trip hop" under "Electronic"); a list may send only
    /// the first few (docs/research.md → Plex API → Genres and styles, #107).
    public let styles: [PlexTag]
    /// Moods such as "Melancholy" (#126, #127). A list may leave them out; the album's own metadata
    /// has them all (docs/research.md → Plex API → Artist and album details).
    public let moods: [PlexTag]
    /// The collections the server's owner put the album in (#126).
    public let collections: [PlexTag]
    /// The album's review or notes (#126).
    public let summary: String?
    public let ultraBlurColors: PlexUltraBlurColors?

    enum CodingKeys: String, CodingKey {
        case ratingKey, title, titleSort, parentRatingKey, parentTitle, year
        case originallyAvailableAt, studio, thumb, leafCount, viewCount, lastViewedAt
        case userRating, addedAt, updatedAt, summary
        case genres = "Genre"
        case styles = "Style"
        case moods = "Mood"
        case collections = "Collection"
        case ultraBlurColors = "UltraBlurColors"
    }

    /// For fakes and tests; the app gets albums by decoding Plex's JSON.
    public init(
        ratingKey: String, title: String, titleSort: String? = nil,
        parentRatingKey: String? = nil, parentTitle: String? = nil, year: Int? = nil,
        originallyAvailableAt: String? = nil, studio: String? = nil, thumb: String? = nil,
        leafCount: Int? = nil, viewCount: Int? = nil, lastViewedAt: Int? = nil,
        userRating: Double? = nil, addedAt: Int? = nil, updatedAt: Int? = nil,
        genres: [PlexTag] = [], styles: [PlexTag] = [], moods: [PlexTag] = [],
        collections: [PlexTag] = [], summary: String? = nil,
        ultraBlurColors: PlexUltraBlurColors? = nil
    ) {
        self.ratingKey = ratingKey
        self.title = title
        self.titleSort = titleSort
        self.parentRatingKey = parentRatingKey
        self.parentTitle = parentTitle
        self.year = year
        self.originallyAvailableAt = originallyAvailableAt
        self.studio = studio
        self.thumb = thumb
        self.leafCount = leafCount
        self.viewCount = viewCount
        self.lastViewedAt = lastViewedAt
        self.userRating = userRating
        self.addedAt = addedAt
        self.updatedAt = updatedAt
        self.genres = genres
        self.styles = styles
        self.moods = moods
        self.collections = collections
        self.summary = summary
        self.ultraBlurColors = ultraBlurColors
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        ratingKey = try container.decode(String.self, forKey: .ratingKey)
        title = try container.decode(String.self, forKey: .title)
        titleSort = try container.decodeIfPresent(String.self, forKey: .titleSort)
        parentRatingKey = try container.decodeIfPresent(String.self, forKey: .parentRatingKey)
        parentTitle = try container.decodeIfPresent(String.self, forKey: .parentTitle)
        year = try container.decodeIfPresent(Int.self, forKey: .year)
        originallyAvailableAt = try container.decodeIfPresent(
            String.self, forKey: .originallyAvailableAt)
        studio = try container.decodeIfPresent(String.self, forKey: .studio)
        thumb = try container.decodeIfPresent(String.self, forKey: .thumb)
        leafCount = try container.decodeIfPresent(Int.self, forKey: .leafCount)
        viewCount = try container.decodeIfPresent(Int.self, forKey: .viewCount)
        lastViewedAt = try container.decodeIfPresent(Int.self, forKey: .lastViewedAt)
        userRating = try container.decodeIfPresent(Double.self, forKey: .userRating)
        addedAt = try container.decodeIfPresent(Int.self, forKey: .addedAt)
        updatedAt = try container.decodeIfPresent(Int.self, forKey: .updatedAt)
        genres = try container.decodeIfPresent([PlexTag].self, forKey: .genres) ?? []
        styles = try container.decodeIfPresent([PlexTag].self, forKey: .styles) ?? []
        moods = PlexTag.list(container, .moods)
        collections = PlexTag.list(container, .collections)
        summary = try? container.decodeIfPresent(String.self, forKey: .summary)
        ultraBlurColors = try container.decodeIfPresent(
            PlexUltraBlurColors.self, forKey: .ultraBlurColors)
    }
}

/// An album's or artist's text about itself, for the About tab (#80). Read on its own, so the
/// library's cached albums and artists stay as they are.
public struct PlexSummary: Decodable, Hashable, Sendable {
    public let ratingKey: String
    public let summary: String?
}

/// A track. Durations are in milliseconds, as Plex sends them.
public struct PlexTrack: Decodable, Hashable, Sendable {
    public let ratingKey: String
    public let title: String
    /// The track number on its disc.
    public let index: Int?
    /// The disc number.
    public let parentIndex: Int?
    public let parentRatingKey: String?
    public let parentTitle: String?
    public let grandparentRatingKey: String?
    public let grandparentTitle: String?
    /// The track's own artist when it differs from the album artist, as on a compilation.
    public let originalTitle: String?
    public let duration: Int?
    public let viewCount: Int?
    public let userRating: Double?
    public let addedAt: Int?
    public let updatedAt: Int?
    public let media: [PlexMedia]

    enum CodingKeys: String, CodingKey {
        case ratingKey, title, index, parentIndex, parentRatingKey, parentTitle
        case grandparentRatingKey, grandparentTitle, originalTitle, duration, viewCount
        case userRating, addedAt, updatedAt
        case media = "Media"
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        ratingKey = try container.decode(String.self, forKey: .ratingKey)
        title = try container.decode(String.self, forKey: .title)
        index = try container.decodeIfPresent(Int.self, forKey: .index)
        parentIndex = try container.decodeIfPresent(Int.self, forKey: .parentIndex)
        parentRatingKey = try container.decodeIfPresent(String.self, forKey: .parentRatingKey)
        parentTitle = try container.decodeIfPresent(String.self, forKey: .parentTitle)
        grandparentRatingKey = try container.decodeIfPresent(
            String.self, forKey: .grandparentRatingKey)
        grandparentTitle = try container.decodeIfPresent(String.self, forKey: .grandparentTitle)
        originalTitle = try container.decodeIfPresent(String.self, forKey: .originalTitle)
        duration = try container.decodeIfPresent(Int.self, forKey: .duration)
        viewCount = try container.decodeIfPresent(Int.self, forKey: .viewCount)
        userRating = try container.decodeIfPresent(Double.self, forKey: .userRating)
        addedAt = try container.decodeIfPresent(Int.self, forKey: .addedAt)
        updatedAt = try container.decodeIfPresent(Int.self, forKey: .updatedAt)
        media = try container.decodeIfPresent([PlexMedia].self, forKey: .media) ?? []
    }

    /// The artist to show for this track: its own, or else the album's.
    public var artist: String? { originalTitle ?? grandparentTitle }
}

/// One version of a track's file.
public struct PlexMedia: Decodable, Hashable, Sendable {
    public let audioCodec: String?
    public let container: String?
    public let bitrate: Int?
    public let duration: Int?
    public let parts: [PlexPart]

    enum CodingKeys: String, CodingKey {
        case audioCodec, container, bitrate, duration
        case parts = "Part"
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        audioCodec = try values.decodeIfPresent(String.self, forKey: .audioCodec)
        container = try values.decodeIfPresent(String.self, forKey: .container)
        bitrate = try values.decodeIfPresent(Int.self, forKey: .bitrate)
        duration = try values.decodeIfPresent(Int.self, forKey: .duration)
        parts = try values.decodeIfPresent([PlexPart].self, forKey: .parts) ?? []
    }
}

/// A file; `key` is the path to stream it from.
public struct PlexPart: Decodable, Hashable, Sendable {
    public let key: String
    public let duration: Int?
    public let container: String?
    /// The file's streams. Plex lists them for one track (`/library/metadata/{key}`), not always
    /// in an album's track list.
    public let streams: [PlexMediaStream]

    enum CodingKeys: String, CodingKey {
        case key, duration, container
        case streams = "Stream"
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        key = try values.decode(String.self, forKey: .key)
        duration = try values.decodeIfPresent(Int.self, forKey: .duration)
        container = try values.decodeIfPresent(String.self, forKey: .container)
        // A stream that doesn't decode leaves the part playable, without its streams.
        streams = (try? values.decodeIfPresent([PlexMediaStream].self, forKey: .streams)) ?? []
    }

    /// The first audio stream, whose `id` names the track's loudness levels (#79).
    public var audioStream: PlexMediaStream? {
        streams.first { $0.streamType == PlexMediaStream.audio }
    }

    /// The lyrics to show (#80): timed ones before plain ones, as a track can have both.
    public var lyricsStream: PlexMediaStream? {
        let lyrics = streams.filter { $0.streamType == PlexMediaStream.lyrics }
        return lyrics.first { $0.timed == true } ?? lyrics.first
    }
}

/// One stream of a file (`Stream`), such as its audio (docs/research.md → Plex API → Loudness
/// levels, #79).
public struct PlexMediaStream: Decodable, Hashable, Sendable {
    /// `streamType` for audio; 1 is video and 3 subtitles.
    public static let audio = 2
    /// `streamType` for lyrics (Plex's API docs, `Stream.streamType`; #80).
    public static let lyrics = 4

    public let id: Int
    public let streamType: Int?
    /// The audio's codec, such as `flac` (#78).
    public let codec: String?
    /// Bits per sample, such as 16 or 24; Plex sends it for lossless audio.
    public let bitDepth: Int?
    /// Samples a second, such as 44100.
    public let samplingRate: Int?
    /// In kbps.
    public let bitrate: Int?
    public let channels: Int?
    /// Lyrics: whether each line carries its time (#80). Plex sends `true`, `1` or `"1"`.
    public let timed: Bool?
    /// Lyrics: the file's format, such as `lrc` or `txt`.
    public let format: String?

    enum CodingKeys: String, CodingKey {
        case id, streamType, codec, bitDepth, samplingRate, bitrate, channels, timed, format
    }

    public init(
        id: Int, streamType: Int?, codec: String? = nil, bitDepth: Int? = nil,
        samplingRate: Int? = nil, bitrate: Int? = nil, channels: Int? = nil, timed: Bool? = nil,
        format: String? = nil
    ) {
        self.id = id
        self.streamType = streamType
        self.codec = codec
        self.bitDepth = bitDepth
        self.samplingRate = samplingRate
        self.bitrate = bitrate
        self.channels = channels
        self.timed = timed
        self.format = format
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        guard let id = try Self.lenientInt(values, .id) else { throw PlexError.invalidResponse }
        self.id = id
        streamType = try Self.lenientInt(values, .streamType)
        // The format's details are extras: one that doesn't read is left out, not the stream.
        codec = try? values.decodeIfPresent(String.self, forKey: .codec)
        bitDepth = (try? Self.lenientInt(values, .bitDepth)) ?? nil
        samplingRate = (try? Self.lenientInt(values, .samplingRate)) ?? nil
        bitrate = (try? Self.lenientInt(values, .bitrate)) ?? nil
        channels = (try? Self.lenientInt(values, .channels)) ?? nil
        format = try? values.decodeIfPresent(String.self, forKey: .format)
        if let flag = try? values.decodeIfPresent(Bool.self, forKey: .timed) {
            timed = flag
        } else {
            timed = ((try? Self.lenientInt(values, .timed)) ?? nil).map { $0 != 0 }
        }
    }

    /// Plex sends ids as numbers, but some servers and proxies send strings; both decode.
    private static func lenientInt(
        _ values: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys
    ) throws -> Int? {
        if let number = try? values.decodeIfPresent(Int.self, forKey: key) { return number }
        return try values.decodeIfPresent(String.self, forKey: key).flatMap { Int($0) }
    }
}
