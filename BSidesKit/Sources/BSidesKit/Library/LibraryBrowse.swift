import Foundation

/// An artist of the library, as the Mac's Artists list shows it (#107): grouped from the cached
/// albums, so it works offline and needs no request.
public struct LibraryArtist: Identifiable, Hashable, Sendable {
    /// The album artist's rating key, or `name:` and the name for albums without one.
    public let id: String
    public let name: String
    public let albumCount: Int
    /// The tracks of its albums, as Plex counts them; albums without a count add nothing.
    public let trackCount: Int
}

/// A genre or a style of the library, as the Mac's Genres & styles list shows it (#107).
public struct LibraryTag: Identifiable, Hashable, Sendable {
    public enum Kind: String, Hashable, Sendable {
        case genre, style
    }

    public let kind: Kind
    /// The tag as most of its albums spell it.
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
        let tags = kind == .genre ? album.genres : album.styles
        return tags.contains { LibraryBrowse.fold($0) == key }
    }
}

/// The library's artists, genres and styles, from its albums (#107). Built once per library: a
/// 10,000-album library groups in a few tens of milliseconds.
///
/// It notes which albums each artist and tag has as it groups them, so a choice in the sidebar
/// finds its albums without going through the whole library again (#149).
public struct LibraryBrowse: Hashable, Sendable {
    /// A–Z as the shelf sorts names: a leading "The" ignored, accents folded.
    public let artists: [LibraryArtist]
    /// A–Z.
    public let genres: [LibraryTag]
    /// A–Z.
    public let styles: [LibraryTag]
    /// The albums it was built from: the library's own storage, not a copy.
    public let library: [Album]
    /// Where each artist's and each tag's albums are in `library`, in its order, by the artist's
    /// or the tag's id.
    private let members: [String: [Int]]

    public init(albums: [Album]) {
        struct Group {
            var name: String
            var albums = 0
            var tracks = 0
        }
        var groups: [String: Group] = [:]
        var tags: [LibraryTag.Kind: [String: (spellings: [String: Int], albums: Int)]] = [:]
        var members: [String: [Int]] = [:]
        for (position, album) in albums.enumerated() {
            let id = Self.artistID(of: album)
            groups[id, default: Group(name: album.artistName ?? "Unknown Artist")].albums += 1
            groups[id]?.tracks += album.trackCount ?? 0
            members[id, default: []].append(position)
            for (kind, names) in [(LibraryTag.Kind.genre, album.genres), (.style, album.styles)] {
                // An album that names a tag twice counts once.
                var seen = Set<String>()
                for name in names {
                    let key = Self.fold(name)
                    guard !key.isEmpty, seen.insert(key).inserted else { continue }
                    tags[kind, default: [:]][key, default: ([:], 0)].albums += 1
                    tags[kind]?[key]?.spellings[name, default: 0] += 1
                    // `LibraryTag.id`'s form. No artist id starts with "genre:" or "style:": they
                    // are rating keys, or "name:" and a name.
                    members["\(kind.rawValue):\(key)", default: []].append(position)
                }
            }
        }
        library = albums
        self.members = members
        artists = groups.map { id, group in
            LibraryArtist(id: id, name: group.name, albumCount: group.albums, trackCount: group.tracks)
        }
        .sorted { Self.isAlphabetical($0.name, $1.name, tieBreak: ($0.id, $1.id)) }
        func list(_ kind: LibraryTag.Kind) -> [LibraryTag] {
            (tags[kind] ?? [:]).map { _, value in
                // The spelling most albums use; ties to the one that sorts first.
                let name = value.spellings.max { a, b in a.value != b.value ? a.value < b.value : a.key > b.key }?.key ?? ""
                return LibraryTag(kind: kind, name: name, albumCount: value.albums)
            }
            .sorted { Self.isAlphabetical($0.name, $1.name, tieBreak: ($0.id, $1.id)) }
        }
        genres = list(.genre)
        styles = list(.style)
    }

    /// The artist an album files under: its album artist's rating key, else its name.
    public static func artistID(of album: Album) -> String {
        album.artistID ?? "name:\(album.artistName ?? "Unknown Artist")"
    }

    /// The albums of the artist or the tag with this id (`LibraryArtist.id`, `LibraryTag.id`), in
    /// the library's order; none for an id it doesn't know.
    public func albums(of id: String) -> [Album] {
        (members[id] ?? []).map { library[$0] }
    }

    /// `artist`'s albums among `albums`, in their order.
    public static func albums(_ albums: [Album], by artist: LibraryArtist.ID) -> [Album] {
        albums.filter { artistID(of: $0) == artist }
    }

    /// The albums among `albums` that carry `tag`, in their order.
    public static func albums(_ albums: [Album], tagged tag: LibraryTag) -> [Album] {
        let key = fold(tag.name)
        switch tag.kind {
        case .genre: return albums.filter { $0.genres.contains { fold($0) == key } }
        case .style: return albums.filter { $0.styles.contains { fold($0) == key } }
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
