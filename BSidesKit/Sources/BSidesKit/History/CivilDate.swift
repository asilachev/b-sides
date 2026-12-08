import Foundation

/// A day of the proleptic Gregorian calendar, from a count of days since 1970-01-01.
///
/// The statistics file years of plays by day, hour and month. `Calendar` does that correctly but
/// slowly; this does the arithmetic directly (Howard Hinnant's `civil_from_days`, public domain),
/// so 100,000 plays take milliseconds (#130). Tests check it against `Calendar`.
struct CivilDate: Hashable, Sendable {
    var year: Int
    var month: Int
    var day: Int

    init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    init(daysSince1970 days: Int) {
        let z = days + 719_468
        let era = (z >= 0 ? z : z - 146_096) / 146_097
        let doe = z - era * 146_097
        let yoe = (doe - doe / 1_460 + doe / 36_524 - doe / 146_096) / 365
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        day = doy - (153 * mp + 2) / 5 + 1
        month = mp < 10 ? mp + 3 : mp - 9
        year = yoe + era * 400 + (month <= 2 ? 1 : 0)
    }

    /// Days since 1970-01-01.
    var daysSince1970: Int {
        let y = month <= 2 ? year - 1 : year
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let mp = month > 2 ? month - 3 : month + 9
        let doy = (153 * mp + 2) / 5 + day - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146_097 + doe - 719_468
    }

    /// 0 for Monday … 6 for Sunday. 1970-01-01 was a Thursday.
    static func weekday(daysSince1970 days: Int) -> Int {
        ((days % 7) + 7 + 3) % 7
    }
}

/// Where a moment falls in the listener's own time zone: its day, hour and weekday.
struct LocalClock: Sendable {
    let timeZone: TimeZone

    /// The local day, as days since 1970-01-01, and the seconds into it.
    func split(_ date: Date) -> (day: Int, seconds: Double) {
        let local = date.timeIntervalSince1970 + Double(timeZone.secondsFromGMT(for: date))
        let day = Int((local / 86_400).rounded(.down))
        return (day, local - Double(day) * 86_400)
    }

    func day(_ date: Date) -> Int { split(date).day }

    /// The moment local midnight starts `day`.
    func start(ofDay day: Int) -> Date {
        let guess = Date(timeIntervalSince1970: Double(day) * 86_400)
        return guess.addingTimeInterval(-Double(timeZone.secondsFromGMT(for: guess)))
    }
}
