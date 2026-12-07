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
        // Each artist's name is folded and compared once, to rank the artists; comparing albums
        // is then mostly comparing numbers, so a 10,000-album shelf sorts in a fraction of a
        // second (#7's timing test).
        let withArtist = albums.map { album in (album, Self.artistName(of: album, artists: artists)) }
        let keys = Set(withArtist.compactMap(\.1)).compactMap { name in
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
        let keyed = withArtist.map { album, artist in
            Keyed(
                album: album,
                // Albums without an artist go after the rest.
                artistRank: artist.flatMap { rank[$0] } ?? ranked.count,
                title: album.titleSort ?? album.title,
                spectrum: self == .colour ? SpineColour.of(album).map(SpectrumPlace.init) : nil)
        }
        return keyed.sorted(by: areInIncreasingOrder).map(\.album)
    }

    private struct Keyed {
        let album: Album
        /// The artist's place in A–Z.
        let artistRank: Int
        let title: String
        /// Where the spine colour stands in the spectrum; only for the colour sort.
        let spectrum: SpectrumPlace?
    }

    private func areInIncreasingOrder(_ a: Keyed, _ b: Keyed) -> Bool {
        switch self {
        case .artist:
            break
        case .year:
            if let order = Self.compare(a.album.year, b.album.year, descending: false) { return order }
        case .dateAdded:
            if let order = Self.compare(a.album.addedAt, b.album.addedAt, descending: true) { return order }
        case .plays:
            if a.album.playCount != b.album.playCount { return a.album.playCount > b.album.playCount }
            if let order = Self.compare(a.album.lastPlayedAt, b.album.lastPlayedAt, descending: true) {
                return order
            }
        case .colour:
            if let order = Self.compare(a.spectrum, b.spectrum, descending: false) { return order }
        }
        return Self.alphabetical(a, b)
    }

    /// A–Z by artist, then year, then title, then rating key.
    private static func alphabetical(_ a: Keyed, _ b: Keyed) -> Bool {
        if a.artistRank != b.artistRank { return a.artistRank < b.artistRank }
        if let order = compare(a.album.year, b.album.year, descending: false) { return order }
        let order = a.title.localizedStandardCompare(b.title)
        if order != .orderedSame { return order == .orderedAscending }
        return a.album.id < b.album.id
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
