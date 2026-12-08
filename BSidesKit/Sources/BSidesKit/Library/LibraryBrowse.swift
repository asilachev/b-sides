import Foundation

/// An artist of the library, as the Mac's Artists list shows it (#107): grouped from the cached
/// albums, so it works offline and needs no request.
public struct LibraryArtist: Identifiable, Hashable, Sendable {
    /// The album artist's rating key; `various` for every compilation (#126); or `name:` and the
    /// name for albums without a key.
    public let id: String
    public let name: String
    public let albumCount: Int
    /// The tracks of its albums, as Plex counts them; albums without a count add nothing.
    public let trackCount: Int
    /// The album artist's rating key, for its photo and details; `nil` for compilations and
    /// albums without one.
    public let ratingKey: String?

    public init(id: String, name: String, albumCount: Int, trackCount: Int, ratingKey: String? = nil) {
        self.id = id
        self.name = name
        self.albumCount = albumCount
        self.trackCount = trackCount
        self.ratingKey = ratingKey
    }

    /// Whether this is "Various Artists", where every compilation files (#126).
    public var isVarious: Bool { id == LibraryBrowse.variousID }
}

/// A group of the library's albums that share a tag (#107, #126): a genre, a style, a mood, a
/// decade, a label or a collection.
public struct LibraryTag: Identifiable, Hashable, Sendable {
    public enum Kind: String, Hashable, Sendable, CaseIterable {
        case genre, style, mood, decade, label, collection
    }

    public let kind: Kind
    /// The tag as most of its albums spell it; a decade as "1990s".
    public let name: String
    public let albumCount: Int

    /// The kind and the folded name: "Trip hop" and "Trip Hop" are one style.
    public var id: String { "\(kind.rawValue):\(LibraryBrowse.fold(name))" }

    public init(kind: Kind, name: String, albumCount: Int) {
        self.kind = kind
        self.name = name
        self.albumCount = albumCount
    }

    /// Whether `album` carries this tag.
    public func matches(_ album: Album) -> Bool {
        let key = LibraryBrowse.fold(name)
        return LibraryBrowse.tags(of: album, kind).contains { LibraryBrowse.fold($0) == key }
    }
}

/// The library's artists and tags, from its albums (#107, #126). Built once per library: a
/// 10,000-album library groups in well under a second (`LibraryBrowseTests`).
public struct LibraryBrowse: Hashable, Sendable {
    /// A–Z as the shelf sorts names: a leading "The" ignored, accents folded; "Various Artists"
    /// last, as the Music app files compilations.
    public let artists: [LibraryArtist]
    /// Each kind's tags: A–Z, decades oldest first.
    public let tags: [LibraryTag.Kind: [LibraryTag]]

    public var genres: [LibraryTag] { tags[.genre] ?? [] }
    public var styles: [LibraryTag] { tags[.style] ?? [] }
    public var moods: [LibraryTag] { tags[.mood] ?? [] }
    public var decades: [LibraryTag] { tags[.decade] ?? [] }
    public var labels: [LibraryTag] { tags[.label] ?? [] }
    public var collections: [LibraryTag] { tags[.collection] ?? [] }

    /// The id every compilation files under.
    public static let variousID = "various"

    public init(albums: [Album]) {
        struct Group {
            var name: String
            var ratingKey: String?
            var albums = 0
            var tracks = 0
        }
        struct Tally {
            var spellings: [String: Int] = [:]
            var albums = 0
        }
        var groups: [String: Group] = [:]
        var tallies: [LibraryTag.Kind: [String: Tally]] = [:]
        // Folding is the slow part, and a library repeats the same few hundred tags.
        var folded: [String: String] = [:]
        func fold(_ name: String) -> String {
            if let key = folded[name] { return key }
            let key = Self.fold(name)
            folded[name] = key
            return key
        }
        for album in albums {
            let id = Self.artistID(of: album)
            if groups[id] == nil {
                groups[id] = Group(
                    name: id == Self.variousID ? "Various Artists" : album.artistName ?? "Unknown Artist",
                    ratingKey: id == Self.variousID ? nil : album.artistID)
            }
            groups[id]?.albums += 1
            groups[id]?.tracks += album.trackCount ?? 0
            for kind in LibraryTag.Kind.allCases {
                // An album that names a tag twice counts once.
                var seen = Set<String>()
                for name in Self.tags(of: album, kind) {
                    let key = fold(name)
                    guard !key.isEmpty, seen.insert(key).inserted else { continue }
                    tallies[kind, default: [:]][key, default: Tally()].albums += 1
                    tallies[kind]?[key]?.spellings[name, default: 0] += 1
                }
            }
        }
        artists = groups.map { id, group in
            LibraryArtist(
                id: id, name: group.name, albumCount: group.albums, trackCount: group.tracks,
                ratingKey: group.ratingKey)
        }
        .sorted { a, b in
            if a.isVarious != b.isVarious { return b.isVarious }
            return Self.isAlphabetical(a.name, b.name, tieBreak: (a.id, b.id))
        }
        var tags: [LibraryTag.Kind: [LibraryTag]] = [:]
        for kind in LibraryTag.Kind.allCases {
            tags[kind] = (tallies[kind] ?? [:]).map { _, tally in
                // The spelling most albums use; ties to the one that sorts first.
                let name = tally.spellings.max { a, b in a.value != b.value ? a.value < b.value : a.key > b.key }?.key ?? ""
                return LibraryTag(kind: kind, name: name, albumCount: tally.albums)
            }
            .sorted { Self.isAlphabetical($0.name, $1.name, tieBreak: ($0.id, $1.id)) }
        }
        self.tags = tags
    }

    /// The artist an album files under: "Various Artists" for a compilation, else its album
    /// artist's rating key, else its name.
    public static func artistID(of album: Album) -> String {
        if let name = album.artistName, isVarious(name) { return variousID }
        return album.artistID ?? "name:\(album.artistName ?? "Unknown Artist")"
    }

    /// Whether an album artist's name is Plex's name for a compilation's.
    public static func isVarious(_ name: String) -> Bool {
        fold(name) == "various artists"
    }

    /// `album`'s tags of one kind, as the cache holds them; its decade as "1990s".
    public static func tags(of album: Album, _ kind: LibraryTag.Kind) -> [String] {
        switch kind {
        case .genre: album.genres
        case .style: album.styles
        case .mood: album.moods
        case .collection: album.collections
        case .label: album.label.map { [$0] } ?? []
        case .decade: album.year.flatMap(decade).map { [$0] } ?? []
        }
    }

    /// "1990s" for 1994; `nil` for a year that can't be one, such as 0.
    public static func decade(_ year: Int) -> String? {
        year > 0 ? "\(year / 10 * 10)s" : nil
    }

    /// `artist`'s albums among `albums`, in their order.
    public static func albums(_ albums: [Album], by artist: LibraryArtist.ID) -> [Album] {
        albums.filter { artistID(of: $0) == artist }
    }

    /// The albums among `albums` that carry `tag`, in their order.
    public static func albums(_ albums: [Album], tagged tag: LibraryTag) -> [Album] {
        let key = fold(tag.name)
        return albums.filter { album in tags(of: album, tag.kind).contains { fold($0) == key } }
    }

    /// The tag with this id, of any kind.
    public func tag(id: LibraryTag.ID) -> LibraryTag? {
        guard let kind = id.split(separator: ":").first.flatMap({ LibraryTag.Kind(rawValue: String($0)) })
        else { return nil }
        return tags[kind]?.first { $0.id == id }
    }

    /// Similar artists as an artist's details name them (#126), each with the library's artist
    /// of that name when there is one: only those can be opened. Plex's list comes from its
    /// online agent and names artists the library may not have.
    public func similar(_ names: [String]) -> [(name: String, artist: LibraryArtist?)] {
        var byName: [String: LibraryArtist] = [:]
        for artist in artists where !artist.isVarious {
            byName[Self.fold(artist.name)] = byName[Self.fold(artist.name)] ?? artist
        }
        var seen = Set<String>()
        return names.compactMap { name in
            let key = Self.fold(name)
            guard !key.isEmpty, seen.insert(key).inserted else { return nil }
            return (name, byName[key])
        }
    }

    /// `count` albums to draw on a station's tile, picked by the station's key so a tile keeps its
    /// covers from run to run (#107). Plex sends no art for its stations.
    public static func sleeves(for key: String, in albums: [Album], count: Int) -> [Album] {
        guard !albums.isEmpty, count > 0 else { return [] }
        // FNV-1a: Swift's own hash changes every run.
        var hash: UInt64 = 0xCBF2_9CE4_8422_2325
        for byte in key.utf8 {
            hash = (hash ^ UInt64(byte)) &* 0x100_0000_01B3
        }
        let step = albums.count / max(count, 1) + 1
        return (0..<min(count, albums.count)).map { n in
            albums[Int((hash &+ UInt64(n * step)) % UInt64(albums.count))]
        }
    }

    /// A tag as it's compared: trimmed, case and accents folded.
    static func fold(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespaces)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    private static func isAlphabetical(_ a: String, _ b: String, tieBreak: (String, String)) -> Bool {
        let order = (AlbumOrder.sortKey(a) ?? "").localizedStandardCompare(AlbumOrder.sortKey(b) ?? "")
        return order == .orderedSame ? tieBreak.0 < tieBreak.1 : order == .orderedAscending
    }
}
