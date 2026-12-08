import BSidesDemo
import Foundation
import Testing

@testable import BSidesKit

/// #130: the statistics are right, in the listener's own days and hours, and fast enough for
/// years of history.
@Suite("Listening statistics")
struct ListeningStatsTests {
    static let belgrade = TimeZone(identifier: "Europe/Belgrade")!

    static func date(_ text: String, in zone: TimeZone = belgrade) -> Date {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = zone
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.date(from: text)!
    }

    static func play(
        _ title: String, by artist: String = "The Paper Lanterns", album: String = "Night Ferry",
        at text: String, listened: Double = 200, finished: Bool = true, genre: String? = "Dream Pop"
    ) -> PlayRecord {
        PlayRecord(
            trackKey: title, title: title, artist: artist, album: album, albumKey: album, genre: genre,
            library: "server:abc", startedAt: date(text), listened: listened, duration: 200, finished: finished)
    }

    @Test func civilDatesMatchTheCalendar() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        for day in stride(from: -40_000, through: 40_000, by: 97) {
            let date = Date(timeIntervalSince1970: Double(day) * 86_400)
            let parts = calendar.dateComponents([.year, .month, .day, .weekday], from: date)
            let civil = CivilDate(daysSince1970: day)
            #expect(civil == CivilDate(year: parts.year!, month: parts.month!, day: parts.day!))
            #expect(civil.daysSince1970 == day)
            // Calendar's weekday 2 is Monday; ours is 0.
            #expect(CivilDate.weekday(daysSince1970: day) == (parts.weekday! + 5) % 7)
        }
    }

    @Test func totalsCountPlaysTimeAndWhatWasHeard() {
        let plays = [
            Self.play("A", at: "2026-12-08 21:10"),
            Self.play("B", at: "2026-12-08 21:14", listened: 30, finished: false),
            Self.play("C", by: "Juniper Static", album: "Field Notes", at: "2026-12-03 08:00"),
            Self.play("D", by: "Juniper Static", album: "Field Notes", at: "2026-06-01 08:00"),
        ]
        let stats = ListeningStats(plays: plays, now: Self.date("2026-12-08 23:00"), timeZone: Self.belgrade)
        let week = stats.totals[.week]!
        #expect(week.plays == 3)
        #expect(week.seconds == 430)
        #expect(week.finished == 2)
        #expect(week.artists == 2)
        #expect(week.albums == 2)
        #expect(week.tracks == 3)
        #expect(week.days == 2)
        #expect(stats.totals[.allTime]!.plays == 4)
        #expect(stats.totals[.month]!.plays == 3)
        #expect(stats.firstPlay == Self.date("2026-06-01 08:00"))
    }

    @Test func rankingsOrderByPlaysThenTime() {
        let plays = [
            Self.play("Low Tide", at: "2026-12-07 20:00"),
            Self.play("Low Tide", at: "2026-12-07 21:00"),
            Self.play("Harbour", at: "2026-12-07 22:00"),
            Self.play("Static", by: "Juniper Static", album: "Field Notes", at: "2026-12-06 20:00", listened: 500),
            Self.play("Old", by: "Moth Choir", album: "Lamps", at: "2025-01-06 20:00"),
        ]
        let stats = ListeningStats(plays: plays, now: Self.date("2026-12-08 12:00"), timeZone: Self.belgrade, limit: 2)
        let week = stats.rankings[.week]!
        #expect(week.artists.map(\.title) == ["The Paper Lanterns", "Juniper Static"])
        #expect(week.artists.first?.plays == 3)
        #expect(week.albums.map(\.title) == ["Night Ferry", "Field Notes"])
        #expect(week.tracks.map(\.title) == ["Low Tide", "Static"])
        #expect(stats.rankings[.allTime]!.artists.count == 2)
    }

    @Test func hoursAndWeekdaysAreTheListenersOwn() {
        // 23:30 in Belgrade on a Monday is 22:30 UTC.
        let plays = [Self.play("A", at: "2026-12-07 23:30", listened: 100)]
        let stats = ListeningStats(plays: plays, now: Self.date("2026-12-08 12:00"), timeZone: Self.belgrade)
        let cells = stats.hours[.allTime]!.filter { $0.seconds > 0 }
        #expect(cells == [ListeningStats.HourCell(weekday: 0, hour: 23, seconds: 100)])
        #expect(stats.hours[.allTime]!.count == 168)
    }

    @Test func streaksCountDaysInARow() {
        let plays = [
            "2026-11-01", "2026-11-02", "2026-11-03", "2026-11-04",  // four in a row
            "2026-12-06", "2026-12-07",  // yesterday and the day before: the current streak
        ].map { Self.play("A", at: $0 + " 20:00") }
        let stats = ListeningStats(plays: plays, now: Self.date("2026-12-08 09:00"), timeZone: Self.belgrade)
        #expect(stats.streaks.current == 2)
        #expect(stats.streaks.longest == 4)
        #expect(stats.streaks.longestEnd == Self.date("2026-11-04 00:00"))
    }

    @Test func theCalendarIsWholeWeeksEndingToday() {
        let stats = ListeningStats(
            plays: [Self.play("A", at: "2026-12-08 20:00", listened: 60)],
            now: Self.date("2026-12-08 22:00"), timeZone: Self.belgrade)
        // Tuesday: 52 whole weeks plus Monday and Tuesday.
        #expect(stats.calendar.count == 52 * 7 + 2)
        #expect(stats.calendar.first?.date == Self.date("2025-12-08 00:00"))
        #expect(stats.calendar.last == ListeningStats.Day(date: Self.date("2026-12-08 00:00"), seconds: 60))
    }

    @Test func monthsAndGenresCoverTheLastYear() {
        let genres = ["Dream Pop", "Dub", "Folk", "Jazz", "Krautrock", "Ambient", "Polka"]
        var plays = genres.enumerated().map { index, genre in
            Self.play("T\(index)", at: "2026-12-0\(index + 1) 20:00", listened: Double(100 * (index + 1)), genre: genre)
        }
        plays.append(Self.play("Older", at: "2025-11-30 20:00", genre: "Dub"))
        let stats = ListeningStats(plays: plays, now: Self.date("2026-12-08 22:00"), timeZone: Self.belgrade)
        #expect(stats.months.count == 12)
        #expect(stats.months.first?.date == Self.date("2026-01-01 00:00"))
        #expect(stats.months.last?.plays == 7)
        #expect(stats.genreNames == ["Polka", "Ambient", "Krautrock", "Jazz", "Folk", ListeningStats.otherGenre])
        let december = stats.genres.filter { $0.month == Self.date("2026-12-01 00:00") }
        #expect(december.first { $0.genre == ListeningStats.otherGenre }?.seconds == 300)
        #expect(stats.genres.count == 12 * 6)
    }

    @Test func onThisDayGathersEarlierYears() {
        let plays = [
            Self.play("A", album: "Night Ferry", at: "2025-12-08 20:00"),
            Self.play("B", album: "Night Ferry", at: "2025-12-08 20:05"),
            Self.play("C", by: "Moth Choir", album: "Lamps", at: "2023-12-08 10:00"),
            Self.play("D", at: "2025-12-09 10:00"),
        ]
        let stats = ListeningStats(plays: plays, now: Self.date("2026-12-08 22:00"), timeZone: Self.belgrade)
        #expect(stats.onThisDay.map(\.year) == [2025, 2023])
        #expect(stats.onThisDay.map(\.yearsAgo) == [1, 3])
        #expect(stats.onThisDay.first?.albums.map(\.title) == ["Night Ferry"])
        #expect(stats.onThisDay.first?.albums.first?.plays == 2)
    }

    @Test func noPlaysMakeEmptyStatistics() {
        let stats = ListeningStats(plays: [], now: .now)
        #expect(stats.totals[.allTime] == ListeningStats.Totals())
        #expect(stats.streaks == ListeningStats.Streaks())
        #expect(stats.genreNames.isEmpty)
    }

    @Test func yearsOfHistoryComputeQuickly() {
        let now = Self.date("2026-12-08 22:00")
        let artists = (0..<400).map { "Artist \($0)" }
        let plays = (0..<100_000).map { index in
            let artist = artists[(index * 7919) % artists.count]
            return PlayRecord(
                trackKey: "\(index % 9000)", title: "Track \(index % 9000)", artist: artist,
                album: "Album \(index % 1200)", albumKey: "\(index % 1200)", genre: "Genre \(index % 23)",
                library: "server:abc", startedAt: now.addingTimeInterval(-Double(index) * 950),
                listened: 180, duration: 200, finished: index % 5 != 0)
        }
        let clock = ContinuousClock()
        var stats = ListeningStats()
        let took = clock.measure {
            stats = ListeningStats(plays: plays, now: now, timeZone: Self.belgrade)
        }
        #expect(stats.totals[.allTime]?.plays == 100_000)
        // About half a second in a debug build on an idle Mac; the bound is generous because
        // other builds share the CI runner and the owner's Mac. A release build takes far less.
        #expect(took < .seconds(6), "100,000 plays took \(took)")
    }

    @Test func theDemoHistoryIsTheSameOnEveryRun() async {
        let now = Self.date("2026-12-08 22:00")
        let first = await DemoPlayHistory.make(now: now, days: 60, timeZone: Self.belgrade)
        let second = await DemoPlayHistory.make(now: now, days: 60, timeZone: Self.belgrade)
        #expect(!first.isEmpty)
        #expect(first == second)
        #expect(first.allSatisfy { $0.isDemo && $0.startedAt <= now })
    }
}
