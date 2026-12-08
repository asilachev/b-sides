import Foundation

/// What the Statistics screen shows, computed from the listening history in one pass (#130):
/// totals and rankings for each period, when the listening happens, the calendar of listening
/// days, streaks, genres month by month, and what played on this day in earlier years.
///
/// Days, hours and weekdays are the listener's own, in `timeZone`; weeks start on Monday. Years of
/// history (100,000 plays) take a fraction of a second: names become numbers once, and the
/// periods count into arrays (`ListeningStatsTests`).
public struct ListeningStats: Sendable {
    /// The windows the rankings cover, each ending now.
    public enum Period: String, CaseIterable, Hashable, Sendable {
        case week, month, year, allTime

        /// Days back from today, today included; `nil` for all time.
        public var days: Int? {
            switch self {
            case .week: 7
            case .month: 30
            case .year: 365
            case .allTime: nil
            }
        }
    }

    public struct Totals: Hashable, Sendable {
        public var plays = 0
        /// Seconds heard.
        public var seconds: Double = 0
        public var finished = 0
        public var artists = 0
        public var albums = 0
        public var tracks = 0
        /// Days with any listening.
        public var days = 0

        public init() {}

        /// The share of plays heard to the end, from 0 to 1.
        public var finishedShare: Double { plays == 0 ? 0 : Double(finished) / Double(plays) }
    }

    /// An artist, album or track in a ranking.
    public struct Ranked: Hashable, Sendable, Identifiable {
        public var id: String
        public var title: String
        /// The artist, for an album or a track.
        public var artist: String?
        /// The album's rating key of its latest play, for its cover.
        public var albumKey: String?
        /// The album's title, for a track's cover.
        public var album: String?
        public var plays: Int
        public var seconds: Double
    }

    public struct Rankings: Hashable, Sendable {
        public var artists: [Ranked] = []
        public var albums: [Ranked] = []
        public var tracks: [Ranked] = []

        public init(artists: [Ranked] = [], albums: [Ranked] = [], tracks: [Ranked] = []) {
            self.artists = artists
            self.albums = albums
            self.tracks = tracks
        }
    }

    /// One hour of the week: `weekday` 0 is Monday, `hour` 0 to 23.
    public struct HourCell: Hashable, Sendable {
        public var weekday: Int
        public var hour: Int
        public var seconds: Double
    }

    public struct Day: Hashable, Sendable {
        /// Local midnight.
        public var date: Date
        public var seconds: Double
    }

    public struct Month: Hashable, Sendable {
        /// Local midnight on the first.
        public var date: Date
        public var seconds: Double
        public var plays: Int
    }

    public struct GenreMonth: Hashable, Sendable {
        public var month: Date
        public var genre: String
        public var seconds: Double
    }

    public struct Streaks: Hashable, Sendable {
        /// Days in a row up to today, or up to yesterday while today has none yet.
        public var current = 0
        public var longest = 0
        /// The last day of the longest streak.
        public var longestEnd: Date?

        public init() {}
    }

    /// What played on today's date in an earlier year.
    public struct EarlierYear: Hashable, Sendable {
        public var year: Int
        public var yearsAgo: Int
        public var seconds: Double
        public var albums: [Ranked]
    }

    public static let otherGenre = "Other"

    public private(set) var totals: [Period: Totals] = [:]
    public private(set) var rankings: [Period: Rankings] = [:]
    public private(set) var hours: [Period: [HourCell]] = [:]
    /// The last `calendarWeeks` weeks, Monday first, up to today, one entry per day.
    public private(set) var calendar: [Day] = []
    /// The last 12 months, oldest first, this month included.
    public private(set) var months: [Month] = []
    /// The top `genreCount` genres of the last 12 months, the rest as `otherGenre`.
    public private(set) var genres: [GenreMonth] = []
    /// The genres in `genres`, largest first.
    public private(set) var genreNames: [String] = []
    public private(set) var streaks = Streaks()
    /// Newest year first.
    public private(set) var onThisDay: [EarlierYear] = []
    /// The first play, if any.
    public private(set) var firstPlay: Date?

    public static let calendarWeeks = 53
    public static let genreCount = 5

    public init() {}

    /// - Parameters:
    ///   - limit: how many each ranking keeps.
    public init(plays: [PlayRecord], now: Date, timeZone: TimeZone = .current, limit: Int = 10) {
        let clock = LocalClock(timeZone: timeZone)
        let today = clock.day(now)
        let todayCivil = CivilDate(daysSince1970: today)
        let thisMonth = todayCivil.year * 12 + todayCivil.month - 1
        let periods = Period.allCases

        // Names become numbers once.
        var artistIDs: [String: Int] = [:], albumIDs: [String: Int] = [:], trackIDs: [String: Int] = [:]
        var artistInfo: [Ranked] = [], albumInfo: [Ranked] = [], trackInfo: [Ranked] = []
        func id(_ key: String, in ids: inout [String: Int], info: inout [Ranked], make: () -> Ranked) -> Int {
            if let found = ids[key] { return found }
            ids[key] = info.count
            info.append(make())
            return info.count - 1
        }

        struct Counts {
            var totals = Totals()
            var artistPlays: [Int] = [], artistSeconds: [Double] = []
            var albumPlays: [Int] = [], albumSeconds: [Double] = []
            var trackPlays: [Int] = [], trackSeconds: [Double] = []
            var albumLatestKey: [Int: String] = [:]
            var hours = [Double](repeating: 0, count: 7 * 24)
            var days = Set<Int>()
        }
        var counts = [Counts](repeating: Counts(), count: periods.count)
        var daySeconds: [Int: Double] = [:]
        var monthSeconds: [Int: (seconds: Double, plays: Int)] = [:]
        var genreSeconds: [Int: [String: Double]] = [:]
        var earlier: [Int: (seconds: Double, albums: [Int: (plays: Int, seconds: Double, key: String?)])] = [:]

        func bump<T: Numeric>(_ array: inout [T], _ index: Int, by value: T) {
            if index >= array.count { array += [T](repeating: 0, count: index - array.count + 1) }
            array[index] += value
        }

        for play in plays {
            let (day, secondsIntoDay) = clock.split(play.startedAt)
            guard day <= today else { continue }
            let age = today - day
            let hour = min(23, max(0, Int(secondsIntoDay / 3_600)))
            let weekday = CivilDate.weekday(daysSince1970: day)
            let civil = CivilDate(daysSince1970: day)
            let month = civil.year * 12 + civil.month - 1
            let heard = max(0, play.listened)

            let artistName = play.artist.isEmpty ? "Unknown artist" : play.artist
            let artist = id(artistName.lowercased(), in: &artistIDs, info: &artistInfo) {
                Ranked(id: "artist:" + artistName.lowercased(), title: artistName, plays: 0, seconds: 0)
            }
            let albumKey = artistName.lowercased() + "\u{1F}" + play.album.lowercased()
            let album = id(albumKey, in: &albumIDs, info: &albumInfo) {
                Ranked(id: "album:" + albumKey, title: play.album, artist: artistName, albumKey: play.albumKey,
                       album: play.album, plays: 0, seconds: 0)
            }
            let trackKey = albumKey + "\u{1F}" + play.title.lowercased()
            let track = id(trackKey, in: &trackIDs, info: &trackInfo) {
                Ranked(id: "track:" + trackKey, title: play.title, artist: artistName, albumKey: play.albumKey,
                       album: play.album, plays: 0, seconds: 0)
            }

            for (index, period) in periods.enumerated() {
                if let days = period.days, age >= days { continue }
                // In place through the subscript, so nothing is copied per play.
                counts[index].totals.plays += 1
                counts[index].totals.seconds += heard
                if play.finished { counts[index].totals.finished += 1 }
                bump(&counts[index].artistPlays, artist, by: 1)
                bump(&counts[index].artistSeconds, artist, by: heard)
                bump(&counts[index].albumPlays, album, by: 1)
                bump(&counts[index].albumSeconds, album, by: heard)
                bump(&counts[index].trackPlays, track, by: 1)
                bump(&counts[index].trackSeconds, track, by: heard)
                if let key = play.albumKey { counts[index].albumLatestKey[album] = key }
                counts[index].hours[weekday * 24 + hour] += heard
                counts[index].days.insert(day)
            }

            daySeconds[day, default: 0] += heard
            if thisMonth - month < 12 {
                monthSeconds[month, default: (0, 0)].seconds += heard
                monthSeconds[month, default: (0, 0)].plays += 1
                if let genre = play.genre, !genre.isEmpty {
                    genreSeconds[month, default: [:]][genre, default: 0] += heard
                }
            }
            if civil.month == todayCivil.month, civil.day == todayCivil.day, civil.year < todayCivil.year {
                var year = earlier[civil.year] ?? (0, [:])
                year.seconds += heard
                var entry = year.albums[album] ?? (0, 0, nil)
                entry.plays += 1
                entry.seconds += heard
                entry.key = play.albumKey ?? entry.key
                year.albums[album] = entry
                earlier[civil.year] = year
            }
            if firstPlay.map({ play.startedAt < $0 }) ?? true { firstPlay = play.startedAt }
        }

        func top(_ plays: [Int], _ seconds: [Double], _ info: [Ranked], keys: [Int: String] = [:]) -> [Ranked] {
            let ranked = plays.indices.filter { plays[$0] > 0 }.sorted {
                plays[$0] != plays[$1] ? plays[$0] > plays[$1]
                    : seconds[$0] != seconds[$1] ? seconds[$0] > seconds[$1] : info[$0].title < info[$1].title
            }
            return ranked.prefix(limit).map { index in
                var entry = info[index]
                entry.plays = plays[index]
                entry.seconds = seconds[index]
                if let key = keys[index] { entry.albumKey = key }
                return entry
            }
        }

        for (index, period) in periods.enumerated() {
            let count = counts[index]
            var totals = count.totals
            totals.artists = count.artistPlays.lazy.filter { $0 > 0 }.count
            totals.albums = count.albumPlays.lazy.filter { $0 > 0 }.count
            totals.tracks = count.trackPlays.lazy.filter { $0 > 0 }.count
            totals.days = count.days.count
            self.totals[period] = totals
            rankings[period] = Rankings(
                artists: top(count.artistPlays, count.artistSeconds, artistInfo),
                albums: top(count.albumPlays, count.albumSeconds, albumInfo, keys: count.albumLatestKey),
                tracks: top(count.trackPlays, count.trackSeconds, trackInfo))
            hours[period] = (0..<(7 * 24)).map { HourCell(weekday: $0 / 24, hour: $0 % 24, seconds: count.hours[$0]) }
        }

        // The calendar: whole weeks, Monday first, ending with today's week.
        let firstDay = today - CivilDate.weekday(daysSince1970: today) - (Self.calendarWeeks - 1) * 7
        calendar = (firstDay...today).map { Day(date: clock.start(ofDay: $0), seconds: daySeconds[$0] ?? 0) }

        months = (0..<12).reversed().map { back in
            let month = thisMonth - back
            let first = CivilDate(year: month / 12, month: month % 12 + 1, day: 1).daysSince1970
            let total = monthSeconds[month] ?? (0, 0)
            return Month(date: clock.start(ofDay: first), seconds: total.seconds, plays: total.plays)
        }

        var genreTotals: [String: Double] = [:]
        for byGenre in genreSeconds.values { for (genre, seconds) in byGenre { genreTotals[genre, default: 0] += seconds } }
        let topGenres = genreTotals.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .prefix(Self.genreCount).map(\.key)
        let hasOther = genreTotals.count > topGenres.count
        genreNames = topGenres + (hasOther ? [Self.otherGenre] : [])
        genres = months.enumerated().flatMap { offset, month in
            let byGenre = genreSeconds[thisMonth - 11 + offset] ?? [:]
            return genreNames.map { name in
                let seconds = name == Self.otherGenre
                    ? byGenre.filter { !topGenres.contains($0.key) }.values.reduce(0, +)
                    : byGenre[name] ?? 0
                return GenreMonth(month: month.date, genre: name, seconds: seconds)
            }
        }

        streaks = Self.streaks(days: Set(daySeconds.filter { $0.value > 0 }.keys), today: today, clock: clock)

        onThisDay = earlier.keys.sorted(by: >).map { year in
            let entry = earlier[year]!
            let albums = entry.albums.sorted {
                $0.value.plays != $1.value.plays ? $0.value.plays > $1.value.plays : $0.key < $1.key
            }.prefix(4).map { index, value in
                var album = albumInfo[index]
                album.plays = value.plays
                album.seconds = value.seconds
                album.albumKey = value.key ?? album.albumKey
                return album
            }
            return EarlierYear(year: year, yearsAgo: todayCivil.year - year, seconds: entry.seconds, albums: albums)
        }
    }

    static func streaks(days: Set<Int>, today: Int, clock: LocalClock) -> Streaks {
        var streaks = Streaks()
        var run = 0
        var previous: Int?
        for day in days.sorted() {
            run = previous == day - 1 ? run + 1 : 1
            if run > streaks.longest || (run == streaks.longest && run > 0) {
                streaks.longest = run
                streaks.longestEnd = clock.start(ofDay: day)
            }
            previous = day
        }
        var end = days.contains(today) ? today : today - 1
        while days.contains(end) {
            streaks.current += 1
            end -= 1
        }
        return streaks
    }
}
