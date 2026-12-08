import Foundation

/// The cached library, prepared once for smart playlists (#127): each album's text folded for
/// case and accents, and its place in A–Z, so every playlist evaluates by comparing prepared
/// values. Build one whenever the library changes; evaluating against it is then quick on
/// 10,000 albums and 100,000 tracks (`SmartPlaylistTests`).
public struct SmartLibrary: Sendable {
    struct Entry: Sendable {
        let album: Album
        let artist: String
        let title: String
        let label: String
        let genres: [String]
        let styles: [String]
        let moods: [String]
        /// The album's place in A–Z by artist, then year and title (`AlbumOrder.artist`).
        let rank: Int
    }

    let entries: [Entry]
    /// The tracks known for each album, by its rating key: the cache's, and any listed since.
    public let tracks: [String: [Track]]

    /// - Parameters:
    ///   - albums: the library's albums, in any order.
    ///   - artists: the cached artists, for their sort names.
    ///   - tracks: the albums' tracks known so far, by album rating key.
    public init(albums: [Album], artists: [String: Artist] = [:], tracks: [String: [Track]] = [:]) {
        let ordered = AlbumOrder.artist.sorted(albums, artists: artists)
        entries = ordered.enumerated().map { index, album in
            Entry(
                album: album, artist: Self.fold(album.artistName), title: Self.fold(album.title),
                label: Self.fold(album.label), genres: album.genres.map(Self.fold),
                styles: album.styles.map(Self.fold), moods: album.moods.map(Self.fold), rank: index)
        }
        self.tracks = tracks
    }

    /// The library with more tracks known, such as an album's listed for playing.
    public func adding(tracks more: [String: [Track]]) -> SmartLibrary {
        SmartLibrary(entries: entries, tracks: tracks.merging(more) { _, new in new })
    }

    private init(entries: [Entry], tracks: [String: [Track]]) {
        self.entries = entries
        self.tracks = tracks
    }

    public var albumCount: Int { entries.count }

    /// Text as the rules compare it: case and accents folded, spaces trimmed.
    static func fold(_ text: String?) -> String {
        (text ?? "").trimmingCharacters(in: .whitespaces)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}

/// What a smart playlist matched, album by album, in its order (#127).
public struct SmartPlaylistResult: Hashable, Sendable {
    /// How much of an album matched.
    public enum Match: Hashable, Sendable {
        /// Every track: the album rules decided it, or there are no track rules.
        case wholeAlbum
        /// These of its tracks, from the tracks known.
        case tracks([Track])
        /// It depends on its tracks, which aren't known yet: listing them decides
        /// (`SmartPlaylistEvaluator.tracks(of:…)`).
        case needsTracks
    }

    public struct Entry: Hashable, Sendable {
        public let album: Album
        public let match: Match
    }

    /// Every album that matched or may match, in the playlist's order, before the limit.
    public let entries: [Entry]

    /// The albums whose tracks are still to list before the rules on tracks can decide.
    public var pendingCount: Int { entries.count { $0.match == .needsTracks } }
}

/// Evaluates smart playlists against a `SmartLibrary` (#127).
///
/// **Album and track rules.** Most fields belong to the album and are always known from the
/// cached library. Track rating, track plays and track length belong to tracks, which the
/// library cache holds only for albums opened so far. A track rule is evaluated over the tracks
/// known; an album whose tracks aren't known, and whose album rules don't settle it, is
/// `needsTracks`: listing its tracks (when playing, or when the playlist opens) decides it
/// (docs/design.md → Smart playlists).
///
/// - With **all**, an album must pass every album rule, then its tracks every track rule.
/// - With **any**, an album that passes an album rule brings all its tracks; otherwise each of
///   its tracks that passes a track rule comes.
/// - With **no rules**, everything matches.
public struct SmartPlaylistEvaluator: Sendable {
    public let playlist: SmartPlaylist
    /// "Now", for "in the last".
    public let now: Date
    private let albumRules: [SmartRule]
    private let trackRules: [SmartRule]
    /// The rules' text, folded once.
    private let folded: [UUID: String]

    public init(_ playlist: SmartPlaylist, now: Date = Date()) {
        self.playlist = playlist
        self.now = now
        albumRules = playlist.rules.filter { $0.field.level == .album }
        trackRules = playlist.rules.filter { $0.field.level == .track }
        folded = Dictionary(
            playlist.rules.map { ($0.id, SmartLibrary.fold($0.text)) }, uniquingKeysWith: { a, _ in a })
    }

    // MARK: Evaluating

    /// The albums that match, in the playlist's order. The limit isn't applied here, since a
    /// track limit needs the tracks: `tracks(of:…)` applies it.
    public func evaluate(_ library: SmartLibrary) -> SmartPlaylistResult {
        var matched: [(entry: SmartLibrary.Entry, match: SmartPlaylistResult.Match)] = []
        matched.reserveCapacity(library.entries.count)
        for entry in library.entries {
            if let match = match(entry, tracks: library.tracks[entry.album.id]) {
                matched.append((entry, match))
            }
        }
        let ordered = sorted(matched.map(\.entry))
        let matches = Dictionary(uniqueKeysWithValues: matched.map { ($0.entry.album.id, $0.match) })
        return SmartPlaylistResult(
            entries: ordered.map { .init(album: $0.album, match: matches[$0.album.id] ?? .wholeAlbum) })
    }

    /// How one album matches, given its tracks if known; `nil` when it doesn't.
    func match(_ entry: SmartLibrary.Entry, tracks: [Track]?) -> SmartPlaylistResult.Match? {
        if albumRules.isEmpty && trackRules.isEmpty { return .wholeAlbum }
        switch playlist.match {
        case .all:
            guard albumRules.allSatisfy({ holds($0, for: entry) }) else { return nil }
            if trackRules.isEmpty { return .wholeAlbum }
            guard let tracks else { return .needsTracks }
            let kept = tracks.filter { track in trackRules.allSatisfy { holds($0, for: track) } }
            return kept.isEmpty ? nil : .tracks(kept)
        case .any:
            if albumRules.contains(where: { holds($0, for: entry) }) { return .wholeAlbum }
            if trackRules.isEmpty { return nil }
            guard let tracks else { return .needsTracks }
            let kept = tracks.filter { track in trackRules.contains { holds($0, for: track) } }
            return kept.isEmpty ? nil : .tracks(kept)
        }
    }

    /// An album's tracks that match, once they're listed: `nil`-free form of `match`.
    public func matchingTracks(of album: Album, among tracks: [Track]) -> [Track] {
        let entry = SmartLibrary(albums: [album]).entries[0]
        switch match(entry, tracks: tracks) {
        case .wholeAlbum: return tracks
        case .tracks(let kept): return kept
        case .needsTracks, nil: return []
        }
    }

    // MARK: Tracks

    /// The playlist's tracks, in order and within its limit, listing the tracks of albums not
    /// known yet with `list` (#127).
    ///
    /// - Parameters:
    ///   - result: what `evaluate` matched.
    ///   - known: tracks already known, by album rating key.
    ///   - cap: the most tracks to return without a limit, so a playlist of the whole library
    ///     doesn't queue all of it.
    ///   - listingAtMost: the most albums to list; the rest are left out, and counted.
    ///   - list: lists an album's tracks, from the server; a failure leaves the album out.
    public func tracks(
        of result: SmartPlaylistResult, known: [String: [Track]] = [:], cap: Int = 2_000,
        listingAtMost maxListings: Int = 300,
        list: @Sendable (Album) async throws -> [Track]
    ) async -> SmartPlaylistTracks {
        var output = SmartPlaylistTracks()
        var listings = 0
        for entry in result.entries {
            if Task.isCancelled { break }
            if isFull(output, cap: cap) {
                output.isLimited = true
                break
            }
            var tracks: [Track]
            switch entry.match {
            case .tracks(let kept):
                tracks = kept
            case .wholeAlbum, .needsTracks:
                if let cached = known[entry.album.id] {
                    tracks = cached
                } else if listings < maxListings {
                    listings += 1
                    do {
                        tracks = try await list(entry.album)
                        output.listed[entry.album.id] = tracks
                    } catch {
                        output.unlistedAlbums += 1
                        continue
                    }
                } else {
                    output.unlistedAlbums += 1
                    continue
                }
                if entry.match == .needsTracks {
                    tracks = matchingTracks(of: entry.album, among: tracks)
                }
            }
            guard !tracks.isEmpty else { continue }
            if let limit = playlist.limit, limit.unit == .tracks {
                tracks = Array(tracks.prefix(max(limit.count - output.tracks.count, 0)))
            } else {
                tracks = Array(tracks.prefix(max(cap - output.tracks.count, 0)))
            }
            output.tracks += tracks
            output.albums.append(entry.album)
        }
        return output
    }

    private func isFull(_ output: SmartPlaylistTracks, cap: Int) -> Bool {
        if let limit = playlist.limit {
            switch limit.unit {
            case .albums: if output.albums.count >= limit.count { return true }
            case .tracks: if output.tracks.count >= limit.count { return true }
            }
        }
        return output.tracks.count >= cap
    }

    // MARK: Rules

    func holds(_ rule: SmartRule, for entry: SmartLibrary.Entry) -> Bool {
        let album = entry.album
        let text = folded[rule.id] ?? ""
        switch rule.field {
        case .artist: return compare(entry.artist, rule.op, text)
        case .album: return compare(entry.title, rule.op, text)
        case .label: return compare(entry.label, rule.op, text)
        case .genre: return compare(tags: entry.genres, rule.op, text)
        case .style: return compare(tags: entry.styles, rule.op, text)
        case .mood: return compare(tags: entry.moods, rule.op, text)
        case .year: return compare(album.year.map(Double.init), rule)
        case .decade:
            guard let year = album.year else { return rule.op == .isNot }
            let decade = Double(year / 10 * 10)
            let wanted = (rule.number / 10).rounded(.down) * 10
            return rule.op == .isNot ? decade != wanted : decade == wanted
        case .added: return compare(album.addedAt, rule)
        case .lastPlayed: return compare(album.lastPlayedAt, rule)
        case .plays: return compare(Double(album.playCount), rule)
        case .rating: return compare(stars: album.rating, rule)
        case .trackRating, .trackPlays, .duration: return false
        }
    }

    func holds(_ rule: SmartRule, for track: Track) -> Bool {
        switch rule.field {
        case .trackRating: compare(stars: track.rating, rule)
        case .trackPlays: compare(Double(track.playCount), rule)
        case .duration: compare(track.duration, rule)
        default: false
        }
    }

    private func compare(_ value: String, _ op: SmartOperator, _ text: String) -> Bool {
        switch op {
        case .is: value == text
        case .isNot: value != text
        case .contains: text.isEmpty || value.contains(text)
        case .doesNotContain: text.isEmpty || !value.contains(text)
        case .beginsWith: value.hasPrefix(text)
        default: false
        }
    }

    /// Tags match when any tag does; "is not" and "does not contain" when none does.
    private func compare(tags: [String], _ op: SmartOperator, _ text: String) -> Bool {
        switch op {
        case .is: tags.contains(text)
        case .isNot: !tags.contains(text)
        case .contains: text.isEmpty || tags.contains { $0.contains(text) }
        case .doesNotContain: text.isEmpty || !tags.contains { $0.contains(text) }
        default: false
        }
    }

    /// Numbers: a missing value matches only "is not".
    private func compare(_ value: Double?, _ rule: SmartRule) -> Bool {
        guard let value else { return rule.op == .isNot }
        switch rule.op {
        case .is: return value == rule.number
        case .isNot: return value != rule.number
        case .atLeast: return value >= rule.number
        case .atMost: return value <= rule.number
        case .between:
            return value >= min(rule.number, rule.upper) && value <= max(rule.number, rule.upper)
        default: return false
        }
    }

    /// Stars: 0–5, from Plex's 0–10, half stars kept, so 3½ is not "at least 4"; unrated
    /// counts as 0, as in the Mac's Music app.
    private func compare(stars rating: Double?, _ rule: SmartRule) -> Bool {
        compare((rating ?? 0) / 2, rule)
    }

    /// Dates: a missing date ("never played") is "not in the last" anything, and nothing else.
    private func compare(_ date: Date?, _ rule: SmartRule) -> Bool {
        switch rule.op {
        case .inTheLast, .notInTheLast:
            let start = rule.period.start(SmartRule.whole(rule.number), before: now)
            let within = date.map { $0 >= start } ?? false
            return rule.op == .inTheLast ? within : !within
        case .before: return date.map { $0 < rule.date } ?? false
        case .after: return date.map { $0 > rule.date } ?? false
        default: return false
        }
    }

    // MARK: Order

    private func sorted(_ entries: [SmartLibrary.Entry]) -> [SmartLibrary.Entry] {
        let sort = playlist.sort
        if sort.key == .random {
            // The same order until the playlist changes, so the list doesn't jump on every
            // library refresh; playing it can still shuffle.
            let seed = Self.hash(playlist.id.uuidString)
            let keyed = entries.map { (Self.mix(seed ^ Self.hash($0.album.id)), $0) }
            return keyed.sorted { $0.0 != $1.0 ? $0.0 < $1.0 : $0.1.rank < $1.1.rank }.map(\.1)
        }
        return entries.sorted { a, b in
            if let order = Self.order(a, b, by: sort.key, descending: sort.descending) { return order }
            return a.rank < b.rank
        }
    }

    /// `nil` when the two tie on the key; missing values go last either way.
    private static func order(
        _ a: SmartLibrary.Entry, _ b: SmartLibrary.Entry, by key: SmartSort.Key, descending: Bool
    ) -> Bool? {
        switch key {
        case .artist:
            return a.rank == b.rank ? nil : (a.rank < b.rank) != descending
        case .album:
            let order = a.title.compare(b.title)
            return order == .orderedSame ? nil : (order == .orderedAscending) != descending
        case .year: return compare(a.album.year, b.album.year, descending)
        case .added: return compare(a.album.addedAt, b.album.addedAt, descending)
        case .plays: return compare(a.album.playCount, b.album.playCount, descending)
        case .lastPlayed: return compare(a.album.lastPlayedAt, b.album.lastPlayedAt, descending)
        case .rating: return compare(a.album.rating, b.album.rating, descending)
        case .random: return nil
        }
    }

    private static func compare<Value: Comparable>(_ a: Value?, _ b: Value?, _ descending: Bool) -> Bool? {
        switch (a, b) {
        case let (x?, y?) where x != y: descending ? x > y : x < y
        case (nil, _?): false
        case (_?, nil): true
        default: nil
        }
    }

    /// SplitMix64's finalizer, so a different seed shuffles the order, not just rotates it.
    private static func mix(_ value: UInt64) -> UInt64 {
        var z = value &+ 0x9E37_79B9_7F4A_7C15
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// FNV-1a: stable across launches, unlike `Hasher`.
    private static func hash(_ text: String) -> UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100_0000_01b3
        }
        return hash
    }
}

/// A smart playlist's tracks, ready to play or list.
public struct SmartPlaylistTracks: Hashable, Sendable {
    public var tracks: [Track] = []
    /// The albums the tracks come from, in order.
    public var albums: [Album] = []
    /// Tracks listed from the server along the way, by album, for the caller to keep.
    public var listed: [String: [Track]] = [:]
    /// Albums left out because their tracks couldn't be listed (offline, or past the listing
    /// budget).
    public var unlistedAlbums = 0
    /// Whether the limit or the cap stopped the list before the last album.
    public var isLimited = false

    public init() {}

    /// The tracks' total length, in seconds.
    public var duration: Double { tracks.reduce(0) { $0 + ($1.duration ?? 0) } }
}
