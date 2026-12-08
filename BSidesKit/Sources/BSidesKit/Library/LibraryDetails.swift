import Foundation

/// What Plex knows about an artist or an album beyond a section's list (#126): the summary (an
/// artist's biography, an album's review), every tag, and for an artist the artists Plex finds
/// similar. It comes from the item's own metadata, `/library/metadata/{key}` (docs/research.md →
/// Plex API → Artist and album details).
///
/// `LibraryStore` keeps one file per item, `details/<key>.json`, so the long texts stay out of
/// `library.json`, and they show offline. The tags also go onto the cached `Artist` and `Album`,
/// where grouping (`LibraryBrowse`) reads them.
public struct LibraryDetails: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Hashable, Sendable {
        case artist, album
    }

    /// The item's rating key.
    public var id: String
    public var kind: Kind
    public var summary: String?
    public var genres: [String]
    public var styles: [String]
    public var moods: [String]
    /// An album's collections; an artist's are left out.
    public var collections: [String]
    /// An artist's countries.
    public var countries: [String]
    /// An artist's similar artists, by name, as Plex's music agent lists them. They need not be
    /// in the library; `LibraryBrowse.similar` finds those that are.
    public var similar: [String]
    /// The item's `updatedAt` when these were fetched: once the item changes, they're stale.
    public var updatedAt: Date?

    public init(
        id: String, kind: Kind, summary: String? = nil, genres: [String] = [],
        styles: [String] = [], moods: [String] = [], collections: [String] = [],
        countries: [String] = [], similar: [String] = [], updatedAt: Date? = nil
    ) {
        self.id = id
        self.kind = kind
        self.summary = summary
        self.genres = genres
        self.styles = styles
        self.moods = moods
        self.collections = collections
        self.countries = countries
        self.similar = similar
        self.updatedAt = updatedAt
    }

    public init(_ plex: PlexArtist) {
        self.init(
            id: plex.ratingKey, kind: .artist, summary: Self.text(plex.summary),
            genres: plex.genres.map(\.tag), styles: plex.styles.map(\.tag),
            moods: plex.moods.map(\.tag), countries: plex.countries.map(\.tag),
            similar: plex.similar.map(\.tag), updatedAt: plex.updatedAt.map(Date.init(plexTime:)))
    }

    public init(_ plex: PlexAlbum) {
        self.init(
            id: plex.ratingKey, kind: .album, summary: Self.text(plex.summary),
            genres: plex.genres.map(\.tag), styles: plex.styles.map(\.tag),
            moods: plex.moods.map(\.tag), collections: plex.collections.map(\.tag),
            updatedAt: plex.updatedAt.map(Date.init(plexTime:)))
    }

    /// Every tag, in the order the inspector and the artist page list them, without repeats.
    public var tags: [String] {
        var seen = Set<String>()
        return (genres + styles + moods + collections + countries).filter {
            seen.insert(LibraryBrowse.fold($0)).inserted
        }
    }

    /// Plex sends an empty string for no summary.
    private static func text(_ summary: String?) -> String? {
        let trimmed = summary?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }

    enum CodingKeys: String, CodingKey {
        case id, kind, summary, genres, styles, moods, collections, countries, similar, updatedAt
    }

    // Lenient, like the records: a field added later reads as empty from an older file.
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        kind = try values.decodeIfPresent(Kind.self, forKey: .kind) ?? .album
        summary = try values.decodeIfPresent(String.self, forKey: .summary)
        genres = try values.decodeIfPresent([String].self, forKey: .genres) ?? []
        styles = try values.decodeIfPresent([String].self, forKey: .styles) ?? []
        moods = try values.decodeIfPresent([String].self, forKey: .moods) ?? []
        collections = try values.decodeIfPresent([String].self, forKey: .collections) ?? []
        countries = try values.decodeIfPresent([String].self, forKey: .countries) ?? []
        similar = try values.decodeIfPresent([String].self, forKey: .similar) ?? []
        updatedAt = try values.decodeIfPresent(Date.self, forKey: .updatedAt)
    }
}

// MARK: - Merging into the records

extension Album {
    /// The album with its details' tags, which are complete where a list's may not be. A kind
    /// the details leave empty keeps what the list sent.
    func applying(_ details: LibraryDetails) -> Album {
        var album = self
        album.genres = details.genres.isEmpty ? genres : details.genres
        album.styles = details.styles.isEmpty ? styles : details.styles
        album.moods = details.moods.isEmpty ? moods : details.moods
        album.collections = details.collections.isEmpty ? collections : details.collections
        album.detailsUpdatedAt = updatedAt ?? .distantPast
        return album
    }

    /// This album, fresh from a list, over the one cached: while the cached details are still
    /// current (the album hasn't changed since), their complete tags stay; otherwise a kind the
    /// list left out keeps the cached tags until the details come again (#126).
    func keepingDetails(of cached: Album?) -> Album {
        guard let cached else { return self }
        var album = self
        album.detailsUpdatedAt = cached.detailsUpdatedAt
        if cached.detailsUpdatedAt == (updatedAt ?? .distantPast) {
            album.genres = cached.genres
            album.styles = cached.styles
            album.moods = cached.moods
            album.collections = cached.collections
        } else {
            if genres.isEmpty { album.genres = cached.genres }
            if styles.isEmpty { album.styles = cached.styles }
            if moods.isEmpty { album.moods = cached.moods }
            if collections.isEmpty { album.collections = cached.collections }
        }
        return album
    }
}

extension Artist {
    /// The artist with its details' tags; see `Album.applying`.
    func applying(_ details: LibraryDetails) -> Artist {
        var artist = self
        artist.genres = details.genres.isEmpty ? genres : details.genres
        artist.styles = details.styles.isEmpty ? styles : details.styles
        artist.moods = details.moods.isEmpty ? moods : details.moods
        artist.countries = details.countries.isEmpty ? countries : details.countries
        artist.detailsUpdatedAt = updatedAt ?? .distantPast
        return artist
    }

    /// See `Album.keepingDetails`.
    func keepingDetails(of cached: Artist?) -> Artist {
        guard let cached else { return self }
        var artist = self
        artist.detailsUpdatedAt = cached.detailsUpdatedAt
        if cached.detailsUpdatedAt == (updatedAt ?? .distantPast) {
            artist.genres = cached.genres
            artist.styles = cached.styles
            artist.moods = cached.moods
            artist.countries = cached.countries
        } else {
            if genres.isEmpty { artist.genres = cached.genres }
            if styles.isEmpty { artist.styles = cached.styles }
            if moods.isEmpty { artist.moods = cached.moods }
            if countries.isEmpty { artist.countries = cached.countries }
        }
        return artist
    }
}
