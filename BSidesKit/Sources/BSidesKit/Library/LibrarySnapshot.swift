import Foundation

/// Everything the device knows about one music section, as `LibraryStore` keeps it and saves it
/// (#7). A value: the shelf takes a copy and sorts it without waiting on the store.
public struct LibrarySnapshot: Hashable, Codable, Sendable {
    /// Artists by rating key.
    public internal(set) var artists: [String: Artist] = [:]
    /// Albums by rating key.
    public internal(set) var albums: [String: Album] = [:]
    /// Where an unfinished first load stopped, so the next one resumes there; `nil` once a first
    /// load has finished.
    public internal(set) var checkpoint: LoadCheckpoint?
    /// When the last full load or refresh finished; `nil` before the first one has.
    public internal(set) var syncedAt: Date?

    public init() {}

    /// Whether a first load has finished, so a refresh can ask only for what changed.
    public var isComplete: Bool { syncedAt != nil && checkpoint == nil }

    /// The newest `updatedAt` among the albums, in Plex's seconds: the next refresh asks for what
    /// changed from here. Taken from the server's own clock, so the device's clock can't skew it.
    var albumsUpdatedThrough: Int? { albums.values.compactMap { $0.updatedAt?.plexTime }.max() }

    /// The newest `updatedAt` among the artists, in Plex's seconds.
    var artistsUpdatedThrough: Int? { artists.values.compactMap { $0.updatedAt?.plexTime }.max() }

    /// The albums in a shelf order.
    public func albums(sortedBy order: AlbumOrder) -> [Album] {
        order.sorted(albums.values, artists: artists)
    }

    enum CodingKeys: String, CodingKey {
        case artists, albums, checkpoint, syncedAt
    }

    // Lenient, like the records: a field added later reads as empty from an older file.
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        artists = try values.decodeIfPresent([String: Artist].self, forKey: .artists) ?? [:]
        albums = try values.decodeIfPresent([String: Album].self, forKey: .albums) ?? [:]
        checkpoint = try values.decodeIfPresent(LoadCheckpoint.self, forKey: .checkpoint)
        syncedAt = try values.decodeIfPresent(Date.self, forKey: .syncedAt)
    }
}

/// Where a first load stopped: the list it was paging through and the next offset to ask for.
public struct LoadCheckpoint: Hashable, Codable, Sendable {
    /// The lists a first load pages through, in order.
    public enum Phase: String, Hashable, Codable, Sendable {
        case artists, albums
    }

    public var phase: Phase
    public var nextOffset: Int

    public init(phase: Phase, nextOffset: Int) {
        self.phase = phase
        self.nextOffset = nextOffset
    }
}

/// The shelf's sort orders (docs/design.md → The shelf → sorts, #7 and #14).
public enum AlbumOrder: String, CaseIterable, Hashable, Codable, Sendable {
    /// A–Z by artist, ignoring a leading "The", then by year, oldest first.
    case artist
    /// By year, oldest first; albums without a year last.
    case year
    /// Newest additions first.
    case dateAdded
    /// Most played first; ties go to the one played last.
    case plays
    /// The spine colours as a spectrum: hues from orange round to red, then greys from white to
    /// black, then albums with no colour (`SpectrumPlace`, #14).
    case colour

    /// The albums in this order. Ties always fall back to A–Z, then to the rating key, so the
    /// order is the same on every sort.
    public func sorted(
        _ albums: some Sequence<Album>, artists: [String: Artist] = [:]
    ) -> [Album] {
        // Sorting moves small integers, not albums, and compares strings as little as it can
        // (#7's timing test, #84):
        // - each artist's name is folded and compared once, to rank the artists;
        // - A–Z sorts album indices by artist rank, year, then title;
        // - the other orders compare their own key, then the album's place in A–Z, a number.
        let albums = Array(albums)
        let names = albums.map { Self.artistName(of: $0, artists: artists) }
        let keys = Set(names.compactMap(\.self)).compactMap { name in
            Self.sortKey(name).map { (name: name, key: $0) }
        }
        let ranked = keys.sorted {
            switch $0.key.localizedStandardCompare($1.key) {
            case .orderedAscending: true
            case .orderedDescending: false
            // Names it calls equal still get a fixed order, whatever order the set gives them.
            case .orderedSame: $0.name < $1.name
            }
        }
        let rank = Dictionary(uniqueKeysWithValues: ranked.enumerated().map { ($1.name, $0) })
        // Albums without an artist go after the rest.
        let artistRanks = names.map { name in name.flatMap { rank[$0] } ?? ranked.count }
        let titles = albums.map { $0.titleSort ?? $0.title }
        // Keys are copied out of the albums first: reading `albums[a].year` inside a comparison
        // copies the whole album in a debug build.
        let years = albums.map(\.year)
        let ids = albums.map(\.id)

        let alphabetical = albums.indices.sorted { a, b in
            if artistRanks[a] != artistRanks[b] { return artistRanks[a] < artistRanks[b] }
            if let order = Self.compare(years[a], years[b], descending: false) { return order }
            let order = titles[a].localizedStandardCompare(titles[b])
            if order != .orderedSame { return order == .orderedAscending }
            return ids[a] < ids[b]
        }
        var place = [Int](repeating: 0, count: albums.count)
        for (position, index) in alphabetical.enumerated() { place[index] = position }

        let order: [Int]
        switch self {
        case .artist:
            order = alphabetical
        case .year:
            order = Self.sorted(alphabetical, by: years, descending: false, then: place)
        case .dateAdded:
            order = Self.sorted(alphabetical, by: albums.map(\.addedAt), descending: true, then: place)
        case .plays:
            let plays = albums.map(\.playCount)
            let lastPlayed = albums.map(\.lastPlayedAt)
            order = alphabetical.sorted { a, b in
                if plays[a] != plays[b] { return plays[a] > plays[b] }
                return Self.compare(lastPlayed[a], lastPlayed[b], descending: true) ?? (place[a] < place[b])
            }
        case .colour:
            let spectrum = albums.map { SpineColour.of($0).map(SpectrumPlace.init) }
            order = Self.sorted(alphabetical, by: spectrum, descending: false, then: place)
        }
        return order.map { albums[$0] }
    }

    /// Album indices by one key, missing values last, then by their place in A–Z.
    private static func sorted<Key: Comparable>(
        _ indices: [Int], by keys: [Key?], descending: Bool, then place: [Int]
    ) -> [Int] {
        indices.sorted { a, b in compare(keys[a], keys[b], descending: descending) ?? (place[a] < place[b]) }
    }

    /// Orders two optional values, missing ones last; `nil` when they're equal.
    private static func compare<Value: Comparable>(
        _ a: Value?, _ b: Value?, descending: Bool
    ) -> Bool? {
        switch (a, b) {
        case let (x?, y?) where x != y: descending ? x > y : x < y
        case (nil, _?): false
        case (_?, nil): true
        default: nil
        }
    }

    /// The name A–Z files an album under: its artist's sort name when the artist is cached, else
    /// the album artist's name as the album has it.
    public static func artistName(of album: Album, artists: [String: Artist] = [:]) -> String? {
        album.artistID.flatMap { artists[$0] }.map { $0.titleSort ?? $0.title } ?? album.artistName
    }

    /// A name as the shelf sorts it: without a leading "The", case and accents folded.
    static func sortKey(_ name: String?) -> String? {
        guard var name = name?.trimmingCharacters(in: .whitespaces), !name.isEmpty else {
            return nil
        }
        if name.count > 4, name.prefix(4).lowercased() == "the " {
            name = String(name.dropFirst(4))
        }
        return name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}
