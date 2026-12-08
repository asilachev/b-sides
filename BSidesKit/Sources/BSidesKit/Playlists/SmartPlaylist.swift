import Foundation

// Local smart playlists (#127): rules over the cached library, kept on the device and never
// written to the Plex server (AGENTS.md → Ground rules → read-only on the library).
//
// Every type here is saved (`SmartPlaylistStore`), so every field decodes leniently: one added
// later reads as its default from an older file (AGENTS.md → Code → Saved data is a promise).

/// A smart playlist: a name, rules, how they combine, an order and an optional limit.
public struct SmartPlaylist: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var name: String
    public var match: SmartMatch
    public var rules: [SmartRule]
    public var sort: SmartSort
    /// `nil` for no limit.
    public var limit: SmartLimit?
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(), name: String, match: SmartMatch = .all, rules: [SmartRule] = [],
        sort: SmartSort = SmartSort(), limit: SmartLimit? = nil, createdAt: Date = Date(),
        updatedAt: Date? = nil
    ) {
        self.id = id
        self.name = name
        self.match = match
        self.rules = rules
        self.sort = sort
        self.limit = limit
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
    }

    enum CodingKeys: String, CodingKey {
        case id, name, match, rules, sort, limit, createdAt, updatedAt
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        name = try values.decodeIfPresent(String.self, forKey: .name) ?? ""
        match = (try? values.decodeIfPresent(SmartMatch.self, forKey: .match)) ?? .all
        // A rule this build can't read (a field from a newer build) is dropped rather than
        // failing the whole playlist.
        rules = ((try? values.decodeIfPresent([Lenient<SmartRule>].self, forKey: .rules)) ?? [])
            .compactMap(\.value)
        sort = (try? values.decodeIfPresent(SmartSort.self, forKey: .sort)) ?? SmartSort()
        limit = try? values.decodeIfPresent(SmartLimit.self, forKey: .limit)
        createdAt = try values.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date(timeIntervalSince1970: 0)
        updatedAt = try values.decodeIfPresent(Date.self, forKey: .updatedAt) ?? createdAt
    }

    /// Whether any rule looks at tracks, which need the album's track list (#127).
    public var hasTrackRules: Bool { rules.contains { $0.field.level == .track } }
}

/// How the rules combine.
public enum SmartMatch: String, Hashable, Codable, Sendable, CaseIterable {
    /// Every rule must hold.
    case all
    /// One rule is enough.
    case any
}

/// What a rule looks at.
public enum SmartField: String, Hashable, Codable, Sendable, CaseIterable {
    case artist, album, genre, style, mood, label, year, decade
    /// When the album was added to the library.
    case added
    /// The album's plays, as Plex counts them (`viewCount`).
    case plays
    /// When the album was last played (`lastViewedAt`).
    case lastPlayed
    /// The album's own star rating.
    case rating
    /// A track's star rating.
    case trackRating
    /// A track's plays.
    case trackPlays
    /// A track's length.
    case duration

    /// What kind of value the field holds, which decides its operators and its editor.
    public enum Kind: Hashable, Sendable {
        case text, tags, number, decade, date, stars, duration
    }

    /// Whether the field belongs to the album, known from the cached library, or to a track,
    /// known only once the album's tracks are listed (docs/design.md → Smart playlists).
    public enum Level: Hashable, Sendable {
        case album, track
    }

    public var kind: Kind {
        switch self {
        case .artist, .album, .label: .text
        case .genre, .style, .mood: .tags
        case .year, .plays, .trackPlays: .number
        case .decade: .decade
        case .added, .lastPlayed: .date
        case .rating, .trackRating: .stars
        case .duration: .duration
        }
    }

    public var level: Level {
        switch self {
        case .trackRating, .trackPlays, .duration: .track
        default: .album
        }
    }

    /// The field's name in the editor.
    public var title: String {
        switch self {
        case .artist: "Artist"
        case .album: "Album"
        case .genre: "Genre"
        case .style: "Style"
        case .mood: "Mood"
        case .label: "Label"
        case .year: "Year"
        case .decade: "Decade"
        case .added: "Date added"
        case .plays: "Album plays"
        case .lastPlayed: "Last played"
        case .rating: "Album rating"
        case .trackRating: "Track rating"
        case .trackPlays: "Track plays"
        case .duration: "Track length"
        }
    }

    /// The operators that make sense for the field, the first being the default.
    public var operators: [SmartOperator] {
        switch kind {
        case .text: [.contains, .is, .isNot, .doesNotContain, .beginsWith]
        case .tags: [.is, .isNot, .contains, .doesNotContain]
        case .number: [.is, .isNot, .atLeast, .atMost, .between]
        case .decade: [.is, .isNot]
        case .date: [.inTheLast, .notInTheLast, .before, .after]
        case .stars: [.atLeast, .atMost, .is, .isNot]
        case .duration: [.atLeast, .atMost, .between]
        }
    }
}

/// How a rule compares.
public enum SmartOperator: String, Hashable, Codable, Sendable, CaseIterable {
    case `is`, isNot, contains, doesNotContain, beginsWith
    case atLeast, atMost, between
    case inTheLast, notInTheLast, before, after

    /// The operator's words in the editor, after the field's name.
    public var title: String {
        switch self {
        case .is: "is"
        case .isNot: "is not"
        case .contains: "contains"
        case .doesNotContain: "does not contain"
        case .beginsWith: "begins with"
        case .atLeast: "is at least"
        case .atMost: "is at most"
        case .between: "is between"
        case .inTheLast: "is in the last"
        case .notInTheLast: "is not in the last"
        case .before: "is before"
        case .after: "is after"
        }
    }
}

/// The unit of "in the last".
public enum SmartPeriod: String, Hashable, Codable, Sendable, CaseIterable {
    case days, weeks, months, years

    /// `count` of these before `now`.
    func start(_ count: Int, before now: Date, calendar: Calendar = Calendar(identifier: .gregorian)) -> Date {
        let component: Calendar.Component =
            switch self {
            case .days: .day
            case .weeks: .weekOfYear
            case .months: .month
            case .years: .year
            }
        return calendar.date(byAdding: component, value: -max(count, 0), to: now) ?? now
    }
}

/// One rule: a field, an operator and a value. Which part of the value counts depends on the
/// field's kind:
/// - text and tags: `text`, folded for case and accents;
/// - numbers: `number`, and `upper` for "between"; years are numbers;
/// - decade: `number`, its first year (1990 for the 1990s);
/// - stars: `number`, 0–5 (an unrated album or track counts as 0);
/// - track length: `number` and `upper`, in seconds;
/// - dates: `number` of `period`s for "in the last", or `date` for before and after.
public struct SmartRule: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var field: SmartField
    public var op: SmartOperator
    public var text: String
    public var number: Double
    public var upper: Double
    public var period: SmartPeriod
    public var date: Date

    public init(
        id: UUID = UUID(), field: SmartField, op: SmartOperator? = nil, text: String = "",
        number: Double = 0, upper: Double = 0, period: SmartPeriod = .days,
        date: Date = Date(timeIntervalSince1970: 0)
    ) {
        self.id = id
        self.field = field
        self.op = op ?? field.operators[0]
        self.text = text
        self.number = number
        self.upper = upper
        self.period = period
        self.date = date
    }

    enum CodingKeys: String, CodingKey {
        case id, field, op, text, number, upper, period, date
    }

    /// A rule's number as a whole number, held within ±1,000,000 so a huge or invalid value
    /// typed into the editor can't trap a conversion (no field needs more: years, plays, days).
    public static func whole(_ value: Double) -> Int {
        guard value.isFinite else { return 0 }
        return Int(min(max(value, -1_000_000), 1_000_000).rounded(.towardZero))
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        let field = try values.decode(SmartField.self, forKey: .field)
        self.field = field
        let op = try? values.decodeIfPresent(SmartOperator.self, forKey: .op)
        self.op = op.flatMap { field.operators.contains($0) ? $0 : nil } ?? field.operators[0]
        text = try values.decodeIfPresent(String.self, forKey: .text) ?? ""
        number = try values.decodeIfPresent(Double.self, forKey: .number) ?? 0
        upper = try values.decodeIfPresent(Double.self, forKey: .upper) ?? 0
        period = (try? values.decodeIfPresent(SmartPeriod.self, forKey: .period)) ?? .days
        date = try values.decodeIfPresent(Date.self, forKey: .date) ?? Date(timeIntervalSince1970: 0)
    }
}

/// The playlist's order. Every key orders albums; tracks keep their album's order (#127).
public struct SmartSort: Hashable, Codable, Sendable {
    public enum Key: String, Hashable, Codable, Sendable, CaseIterable {
        case artist, album, year, added, plays, lastPlayed, rating, random

        public var title: String {
            switch self {
            case .artist: "Artist"
            case .album: "Album"
            case .year: "Year"
            case .added: "Date added"
            case .plays: "Most played"
            case .lastPlayed: "Last played"
            case .rating: "Rating"
            case .random: "Random"
            }
        }

        /// The natural direction: A–Z and oldest year first; newest, most and highest first.
        public var descendsByDefault: Bool {
            switch self {
            case .artist, .album, .year, .random: false
            case .added, .plays, .lastPlayed, .rating: true
            }
        }
    }

    public var key: Key
    public var descending: Bool

    public init(key: Key = .artist, descending: Bool? = nil) {
        self.key = key
        self.descending = descending ?? key.descendsByDefault
    }

    enum CodingKeys: String, CodingKey { case key, descending }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        key = (try? values.decodeIfPresent(Key.self, forKey: .key)) ?? .artist
        descending = try values.decodeIfPresent(Bool.self, forKey: .descending) ?? key.descendsByDefault
    }
}

/// At most this many albums or tracks.
public struct SmartLimit: Hashable, Codable, Sendable {
    public enum Unit: String, Hashable, Codable, Sendable, CaseIterable {
        case albums, tracks
    }

    public var count: Int
    public var unit: Unit

    public init(count: Int, unit: Unit) {
        self.count = count
        self.unit = unit
    }

    enum CodingKeys: String, CodingKey { case count, unit }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        count = try values.decodeIfPresent(Int.self, forKey: .count) ?? 25
        unit = (try? values.decodeIfPresent(Unit.self, forKey: .unit)) ?? .tracks
    }
}

/// A value that decodes to `nil` instead of failing its list.
struct Lenient<Value: Decodable>: Decodable {
    let value: Value?

    init(from decoder: any Decoder) throws {
        value = try? Value(from: decoder)
    }
}

// MARK: Templates

extension SmartPlaylist {
    /// The starting points the editor offers (#127: the user starts with none, and picks one or
    /// starts blank). Generic rules only, so they suit any library.
    public static func templates(now: Date = Date()) -> [SmartPlaylist] {
        [
            SmartPlaylist(
                name: "Recently added",
                rules: [SmartRule(field: .added, op: .inTheLast, number: 1, period: .months)],
                sort: SmartSort(key: .added), createdAt: now),
            SmartPlaylist(
                name: "Never played",
                rules: [SmartRule(field: .plays, op: .is, number: 0)],
                sort: SmartSort(key: .random), limit: SmartLimit(count: 25, unit: .albums),
                createdAt: now),
            SmartPlaylist(
                name: "Most played",
                rules: [SmartRule(field: .plays, op: .atLeast, number: 1)],
                sort: SmartSort(key: .plays), limit: SmartLimit(count: 100, unit: .tracks),
                createdAt: now),
            SmartPlaylist(
                name: "Top rated",
                match: .any,
                rules: [
                    SmartRule(field: .rating, op: .atLeast, number: 4),
                    SmartRule(field: .trackRating, op: .atLeast, number: 4),
                ],
                sort: SmartSort(key: .rating), createdAt: now),
            SmartPlaylist(
                name: "The 1990s",
                rules: [SmartRule(field: .decade, op: .is, number: 1990)],
                sort: SmartSort(key: .year), createdAt: now),
            SmartPlaylist(
                name: "Long tracks",
                rules: [SmartRule(field: .duration, op: .atLeast, number: 8 * 60)],
                sort: SmartSort(key: .artist), createdAt: now),
        ]
    }
}
