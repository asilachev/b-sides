#if os(macOS)
import BSidesKit
import Charts
import SwiftUI

/// The Statistics screen (#130, frame `Mac · Statistics (#130)`): what the listening history adds
/// up to, laid out like a printed report: a kicker, a headline in the display face and a short
/// lede for each section, big numerals with mono labels, hairline rules between small charts,
/// and rankings. The interface stays grayscale; the covers carry the only colour (docs/design.md
/// → Statistics, → Look).
struct StatisticsView: View {
    let history: PlayHistory
    let library: LoadedLibrary
    let covers: CoverStore
    /// The rankings' and the totals' window, kept between launches.
    @AppStorage("StatisticsPeriod", store: StorageLocation.defaults) private var period: ListeningStats.Period = .month
    @State private var stats: ListeningStats?

    var body: some View {
        ScrollView {
            if let stats {
                StatisticsReport(stats: stats, period: $period, library: library, covers: covers, isEmpty: plays.isEmpty)
            }
        }
        .background(Palette.background)
        .task(id: StatsKey(revision: history.revision, demo: library.isDemo, day: Self.today)) {
            let plays = plays
            let now = Date.now
            stats = await Task.detached(priority: .userInitiated) {
                ListeningStats(plays: plays, now: now)
            }.value
        }
    }

    /// The demo's shelf shows the demo's plays; a server's shelf shows every real play, from any
    /// server or device.
    private var plays: [PlayRecord] {
        history.plays.filter { $0.isDemo == library.isDemo }
    }

    private struct StatsKey: Hashable {
        var revision: Int
        var demo: Bool
        var day: Int
    }

    private static var today: Int { Int(Date.now.timeIntervalSince1970 / 86_400) }
}

extension ListeningStats.Period {
    var label: String {
        switch self {
        case .week: "7 days"
        case .month: "30 days"
        case .year: "12 months"
        case .allTime: "All time"
        }
    }

    /// For the lede: "in the last 30 days".
    var phrase: String {
        switch self {
        case .week: "in the last 7 days"
        case .month: "in the last 30 days"
        case .year: "in the last 12 months"
        case .allTime: "since the first play"
        }
    }
}

/// The report itself, apart from where its numbers come from, so a debug run can render it
/// offscreen (`StatisticsRender`).
struct StatisticsReport: View {
    let stats: ListeningStats
    @Binding var period: ListeningStats.Period
    let library: LoadedLibrary
    let covers: CoverStore
    var isEmpty = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if isEmpty {
                emptyNote
            } else {
                keyBand
                topSection
                rhythmSection
                tasteSection
                if !stats.onThisDay.isEmpty { onThisDaySection }
            }
        }
        .padding(.horizontal, 36)
        .padding(.top, 28)
        .padding(.bottom, 48)
        .frame(maxWidth: 1_120, alignment: .leading)
        .frame(maxWidth: .infinity)
        .foregroundStyle(Palette.ink)
    }

    private var totals: ListeningStats.Totals { stats.totals[period] ?? .init() }
    private var rankings: ListeningStats.Rankings { stats.rankings[period] ?? .init() }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .bottom, spacing: 24) {
            VStack(alignment: .leading, spacing: 6) {
                Kicker(text: kicker)
                Text("Listening")
                    .font(Typeface.display(46))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            PeriodPicker(period: $period)
                .padding(.bottom, 8)
        }
        .padding(.bottom, 18)
    }

    private var kicker: String {
        guard let first = stats.firstPlay else { return "Statistics · nothing yet" }
        let total = stats.totals[.allTime]?.plays ?? 0
        return "Statistics · \(total.formatted()) plays since \(first.formatted(.dateTime.month(.abbreviated).year()))"
    }

    private var emptyNote: some View {
        VStack(alignment: .leading, spacing: 8) {
            Rule()
            Text("Nothing played yet")
                .font(Typeface.display(26, relativeTo: .title))
                .padding(.top, 18)
            Text("Every track you play is counted here, on this device and in your own iCloud. Play an album and come back.")
                .font(.callout)
                .foregroundStyle(Palette.ink2)
                .frame(maxWidth: 440, alignment: .leading)
        }
    }

    // MARK: Key band

    private var keyBand: some View {
        VStack(spacing: 0) {
            Rule(weight: 1.5)
            HStack(alignment: .top, spacing: 0) {
                KeyFigure(value: Self.hours(totals.seconds), unit: "h", label: "Listened")
                KeyDivider()
                KeyFigure(value: totals.plays.formatted(), label: "Plays")
                KeyDivider()
                KeyFigure(value: totals.artists.formatted(), label: "Artists")
                KeyDivider()
                KeyFigure(value: totals.albums.formatted(), label: "Albums")
                KeyDivider()
                KeyFigure(value: Self.percent(totals.finishedShare), unit: "%", label: "Heard out")
                KeyDivider()
                KeyFigure(
                    value: "\(stats.streaks.current)", unit: "best \(stats.streaks.longest)",
                    label: "Day streak")
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 16)
            Rule()
        }
    }

    // MARK: Top

    private var topSection: some View {
        ReportSection(
            kicker: "On repeat",
            title: rankings.albums.first.map { "\($0.title) above all" } ?? "On repeat",
            lede: "The albums, artists and tracks you played most \(period.phrase), by plays."
        ) {
            VStack(alignment: .leading, spacing: 0) {
                CoverRanking(albums: Array(rankings.albums.prefix(5)), library: library, covers: covers)
                    .padding(.bottom, 22)
                Rule()
                HStack(alignment: .top, spacing: 0) {
                    Cell(label: "Artists") {
                        BarRanking(entries: Array(rankings.artists.prefix(8)), detail: { _ in nil })
                    }
                    CellDivider()
                    Cell(label: "Tracks") {
                        BarRanking(entries: Array(rankings.tracks.prefix(8)), detail: { $0.artist })
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Rhythm

    private var rhythmSection: some View {
        let peak = (stats.hours[period] ?? []).max { $0.seconds < $1.seconds }
        return ReportSection(
            kicker: "Rhythm",
            title: peak.map { "\(Self.weekdays[$0.weekday])s at \(Self.hourName($0.hour))" } ?? "When you listen",
            lede: "When the music plays: each hour of the week \(period.phrase), and every day of the last year."
        ) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: 0) {
                    Cell(label: "Hour by weekday", note: "Darker is more listening") {
                        HourHeatmap(cells: stats.hours[period] ?? [])
                            .frame(height: 176)
                    }
                    .frame(maxWidth: .infinity)
                    .layoutPriority(1)
                    CellDivider()
                    Cell(label: "Month by month", note: "Hours, the last 12 months") {
                        MonthBars(months: stats.months)
                            .frame(height: 176)
                    }
                    .frame(width: 300)
                }
                .fixedSize(horizontal: false, vertical: true)
                Rule()
                Cell(label: "Listening days", note: calendarNote) {
                    DayCalendar(days: stats.calendar)
                        .frame(height: 132)
                }
            }
        }
    }

    private var calendarNote: String {
        let active = stats.calendar.filter { $0.seconds > 0 }.count
        return "\(active) of the last \(stats.calendar.count) days · longest run \(stats.streaks.longest) days"
    }

    // MARK: Taste

    private var tasteSection: some View {
        ReportSection(
            kicker: "Taste",
            title: stats.genreNames.first.map { "Mostly \($0.lowercased())" } ?? "How your taste moves",
            lede: "Genres month by month over the last year, from each album's first genre; the rest are grouped."
        ) {
            Cell(label: "Genres", note: nil) {
                GenreChart(genres: stats.genres, names: stats.genreNames)
                    .frame(height: 210)
            }
        }
    }

    // MARK: On this day

    private var onThisDaySection: some View {
        ReportSection(
            kicker: "On this day",
            title: "\(Date.now.formatted(.dateTime.day().month(.wide))), earlier",
            lede: "What you played on this date in other years."
        ) {
            VStack(spacing: 0) {
                ForEach(stats.onThisDay, id: \.year) { year in
                    EarlierYearRow(year: year, library: library, covers: covers)
                    Rule()
                }
            }
        }
    }

    // MARK: Formatting

    static let weekdays = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"]

    static func hourName(_ hour: Int) -> String {
        switch hour {
        case 0: "midnight"
        case 12: "noon"
        default: hour < 12 ? "\(hour) am" : "\(hour - 12) pm"
        }
    }

    static func hours(_ seconds: Double) -> String {
        let hours = seconds / 3_600
        return hours < 10 ? hours.formatted(.number.precision(.fractionLength(1))) : Int(hours.rounded()).formatted()
    }

    static func percent(_ share: Double) -> String {
        Int((share * 100).rounded()).formatted()
    }
}

// MARK: - Pieces

/// Small capitals in the mono face, above a headline or a figure.
private struct Kicker: View {
    let text: String

    var body: some View {
        Text(text.uppercased())
            .font(Typeface.mono(10.5, weight: .medium))
            .tracking(1.2)
            .foregroundStyle(Palette.ink2)
            .lineLimit(1)
    }
}

/// A hairline across the report.
private struct Rule: View {
    var weight: Double = 0.75

    var body: some View {
        Rectangle()
            .fill(weight > 1 ? Palette.ink : Palette.ink3.opacity(0.55))
            .frame(height: weight)
    }
}

private struct CellDivider: View {
    var body: some View {
        Rectangle()
            .fill(Palette.ink3.opacity(0.55))
            .frame(width: 0.75)
    }
}

private struct KeyDivider: View {
    var body: some View {
        Rectangle()
            .fill(Palette.ink3.opacity(0.55))
            .frame(width: 0.75)
            .padding(.vertical, 2)
    }
}

/// A big numeral with its unit and a mono label beneath.
private struct KeyFigure: View {
    let value: String
    var unit: String?
    let label: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value)
                    .font(Typeface.display(40, relativeTo: .largeTitle))
                    .monospacedDigit()
                if let unit {
                    Text(unit)
                        .font(Typeface.mono(11))
                        .foregroundStyle(Palette.ink2)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            Kicker(text: label)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .accessibilityElement(children: .combine)
    }
}

/// A report section: kicker, headline, lede, a heavy rule, then the content.
private struct ReportSection<Content: View>: View {
    let kicker: String
    let title: String
    let lede: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Kicker(text: kicker)
                .padding(.bottom, 6)
            Text(title)
                .font(Typeface.display(30, relativeTo: .title))
                .lineLimit(2)
                .padding(.bottom, 6)
            Text(lede)
                .font(.callout)
                .foregroundStyle(Palette.ink2)
                .frame(maxWidth: 560, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 16)
            Rule(weight: 1.5)
            content
        }
        .padding(.top, 44)
    }
}

/// One small chart in the grid: a mono label above, an optional note below.
private struct Cell<Content: View>: View {
    let label: String
    var note: String?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Kicker(text: label)
            content
            if let note {
                Text(note.uppercased())
                    .font(Typeface.mono(9.5))
                    .tracking(0.6)
                    .foregroundStyle(Palette.ink3)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 18)
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

/// Pills in the mono face; the chosen one is ink.
private struct PeriodPicker: View {
    @Binding var period: ListeningStats.Period

    var body: some View {
        HStack(spacing: 4) {
            ForEach(ListeningStats.Period.allCases, id: \.self) { choice in
                Button {
                    period = choice
                } label: {
                    Text(choice.label.uppercased())
                        .font(Typeface.mono(10, weight: .medium))
                        .tracking(0.8)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .foregroundStyle(choice == period ? Color.white : Palette.ink2)
                        .background(choice == period ? Palette.ink : Color.clear, in: .capsule)
                        .overlay(Capsule().strokeBorder(Palette.ink3.opacity(choice == period ? 0 : 0.6), lineWidth: 0.75))
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(choice == period ? .isSelected : [])
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Period")
    }
}

/// The top albums as covers, largest first: the report's colour.
private struct CoverRanking: View {
    let albums: [ListeningStats.Ranked]
    let library: LoadedLibrary
    let covers: CoverStore

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            ForEach(Array(albums.enumerated()), id: \.element.id) { index, album in
                VStack(alignment: .leading, spacing: 8) {
                    StatsCover(album: album, library: library, covers: covers)
                        .frame(maxWidth: .infinity)
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("\(index + 1)")
                            .font(Typeface.display(22))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(album.title)
                                .font(.callout.weight(.semibold))
                                .lineLimit(1)
                            Text((album.artist ?? "").uppercased())
                                .font(Typeface.mono(9.5))
                                .foregroundStyle(Palette.ink2)
                                .lineLimit(1)
                            Text("\(album.plays) PLAYS · \(StatisticsReport.hours(album.seconds)) H")
                                .font(Typeface.mono(9.5))
                                .foregroundStyle(Palette.ink3)
                                .lineLimit(1)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
            ForEach(albums.count..<5, id: \.self) { _ in
                Color.clear.frame(maxWidth: .infinity)
            }
        }
        .padding(.top, 20)
    }
}

/// An album's cover from the library on the shelf, or a grey well when it isn't there.
struct StatsCover: View {
    let album: ListeningStats.Ranked
    let library: LoadedLibrary
    let covers: CoverStore
    var size: Double = 240

    var body: some View {
        let shelf = Self.shelfAlbum(album, in: library)
        // A square as wide as it's given, the cover filling it.
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                InspectorCover(album: shelf, covers: covers, size: size)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .clipShape(.rect(cornerRadius: 3))
            .task(id: shelf?.id) {
                if let shelf { await covers.load(shelf, pixels: Int(size * 2)) }
            }
    }

    static func shelfAlbum(_ album: ListeningStats.Ranked, in library: LoadedLibrary) -> ShelfAlbum? {
        library.album(id: album.albumKey, title: album.album ?? album.title, artist: album.artist ?? "")
            .map(ShelfAlbum.init)
    }
}

/// Ranked rows with a bar for each, the leader's bar in ink.
private struct BarRanking: View {
    let entries: [ListeningStats.Ranked]
    let detail: (ListeningStats.Ranked) -> String?

    var body: some View {
        let most = Double(entries.first?.plays ?? 1)
        VStack(alignment: .leading, spacing: 9) {
            ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                HStack(spacing: 10) {
                    Text("\(index + 1)")
                        .font(Typeface.mono(10))
                        .foregroundStyle(Palette.ink3)
                        .frame(width: 16, alignment: .trailing)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(entry.title)
                            .font(.callout)
                            .lineLimit(1)
                        if let detail = detail(entry) {
                            Text(detail.uppercased())
                                .font(Typeface.mono(9))
                                .foregroundStyle(Palette.ink3)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    GeometryReader { proxy in
                        Rectangle()
                            .fill(index == 0 ? Palette.ink : Palette.ink3.opacity(0.7))
                            .frame(width: max(2, proxy.size.width * Double(entry.plays) / most), height: 7)
                            .frame(maxHeight: .infinity)
                    }
                    .frame(width: 84, height: 14)
                    Text(entry.plays.formatted())
                        .font(Typeface.mono(10))
                        .monospacedDigit()
                        .foregroundStyle(Palette.ink2)
                        .frame(width: 34, alignment: .trailing)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// Listening by hour of the week: one square per hour, darker for more.
private struct HourHeatmap: View {
    let cells: [ListeningStats.HourCell]

    var body: some View {
        let most = max(cells.map(\.seconds).max() ?? 1, 1)
        Chart(cells, id: \.self) { cell in
            // Monday on top: row 0 is drawn highest.
            let top = 7 - Double(cell.weekday)
            RectangleMark(
                xStart: .value("Hour", Double(cell.hour) + 0.07), xEnd: .value("Hour", Double(cell.hour) + 0.93),
                yStart: .value("Weekday", top - 0.9), yEnd: .value("Weekday", top - 0.1))
                .foregroundStyle(Self.shade(cell.seconds / most))
                .cornerRadius(1.5)
        }
        .chartXScale(domain: 0...24.0)
        .chartYScale(domain: 0...7.0)
        .chartXAxis {
            AxisMarks(values: [0.5, 6.5, 12.5, 18.5, 23.5]) { value in
                AxisValueLabel(centered: false) {
                    if let hour = value.as(Double.self) { Text(String(format: "%02d", Int(hour))) }
                }
                .font(Typeface.mono(9))
                .foregroundStyle(Palette.ink3)
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: (0..<7).map { 6.5 - Double($0) }) { value in
                AxisValueLabel {
                    if let row = value.as(Double.self) { Text(StatsAxis.weekdayShort[6 - Int(row)]) }
                }
                .font(Typeface.mono(9))
                .foregroundStyle(Palette.ink3)
            }
        }
        .accessibilityLabel("Listening by hour and weekday")
    }

    /// From the panel's grey to ink, never quite empty so the grid reads.
    static func shade(_ amount: Double) -> Color {
        amount <= 0 ? Palette.panel : Palette.ink.opacity(0.1 + 0.9 * pow(amount, 0.75))
    }
}

/// Hours per month for a year; the busiest month in ink.
private struct MonthBars: View {
    let months: [ListeningStats.Month]

    var body: some View {
        let peak = months.max { $0.seconds < $1.seconds }
        Chart(months, id: \.date) { month in
            BarMark(
                x: .value("Month", month.date, unit: .month),
                y: .value("Hours", month.seconds / 3_600),
                width: .ratio(0.7))
                .foregroundStyle(month.date == peak?.date ? Palette.ink : Palette.ink3.opacity(0.75))
                .annotation(position: .top, spacing: 3) {
                    if month.date == peak?.date, month.seconds > 0 {
                        Text(StatisticsReport.hours(month.seconds))
                            .font(Typeface.mono(9, weight: .medium))
                    }
                }
        }
        .chartXAxis {
            AxisMarks(values: .stride(by: .month, count: 2)) { _ in
                AxisValueLabel(format: .dateTime.month(.narrow), centered: true)
                    .font(Typeface.mono(9))
                    .foregroundStyle(Palette.ink3)
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { _ in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 3]))
                    .foregroundStyle(Palette.ink3.opacity(0.6))
                AxisValueLabel()
                    .font(Typeface.mono(9))
                    .foregroundStyle(Palette.ink3)
            }
        }
        .accessibilityLabel("Hours listened per month")
    }
}

/// A year of days, a column per week and Monday on top, darker for more listening.
private struct DayCalendar: View {
    let days: [ListeningStats.Day]

    var body: some View {
        let most = max(days.map(\.seconds).max() ?? 1, 1)
        let placed = days.enumerated().map { index, day in (week: index / 7, weekday: index % 7, day: day) }
        let firsts = placed.filter { Calendar.current.component(.day, from: $0.day.date) == 1 }
        Chart(placed, id: \.day.date) { item in
            // Monday on top: row 0 is drawn highest.
            let top = 7 - Double(item.weekday)
            RectangleMark(
                xStart: .value("Week", Double(item.week) + 0.08), xEnd: .value("Week", Double(item.week) + 0.92),
                yStart: .value("Weekday", top - 0.92), yEnd: .value("Weekday", top - 0.08))
                .foregroundStyle(HourHeatmap.shade(item.day.seconds / most))
                .cornerRadius(1.5)
        }
        .chartXScale(domain: 0...Double(ListeningStats.calendarWeeks))
        .chartYScale(domain: 0...7.0)
        .chartXAxis {
            AxisMarks(values: firsts.map { Double($0.week) }) { value in
                AxisValueLabel(anchor: .topLeading) {
                    if let week = value.as(Double.self), let item = firsts.first(where: { Double($0.week) == week }) {
                        Text(item.day.date.formatted(.dateTime.month(.abbreviated)).uppercased())
                    }
                }
                .font(Typeface.mono(9))
                .foregroundStyle(Palette.ink3)
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: [6.5, 4.5, 2.5, 0.5]) { value in
                AxisValueLabel {
                    if let row = value.as(Double.self) { Text(StatsAxis.weekdayShort[6 - Int(row)]) }
                }
                .font(Typeface.mono(9))
                .foregroundStyle(Palette.ink3)
            }
        }
        .accessibilityLabel("Days with listening over the last year")
    }
}

/// Hours per month by genre, stacked, in greys from ink to light.
private struct GenreChart: View {
    let genres: [ListeningStats.GenreMonth]
    let names: [String]

    var body: some View {
        HStack(alignment: .top, spacing: 24) {
            Chart(genres, id: \.self) { item in
                BarMark(
                    x: .value("Month", item.month, unit: .month),
                    y: .value("Hours", item.seconds / 3_600),
                    width: .ratio(0.72))
                    .foregroundStyle(by: .value("Genre", item.genre))
            }
            .chartForegroundStyleScale(domain: names, range: Self.shades(names.count))
            .chartLegend(.hidden)
            .chartXAxis {
                AxisMarks(values: .stride(by: .month)) { _ in
                    AxisValueLabel(format: .dateTime.month(.abbreviated), centered: true)
                        .font(Typeface.mono(9))
                        .foregroundStyle(Palette.ink3)
                }
            }
            .chartYAxis {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) { _ in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 3]))
                        .foregroundStyle(Palette.ink3.opacity(0.6))
                    AxisValueLabel()
                        .font(Typeface.mono(9))
                        .foregroundStyle(Palette.ink3)
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(names.enumerated()), id: \.element) { index, name in
                    HStack(spacing: 8) {
                        Rectangle()
                            .fill(Self.shades(names.count)[index])
                            .frame(width: 10, height: 10)
                        Text(name.uppercased())
                            .font(Typeface.mono(9.5))
                            .foregroundStyle(Palette.ink2)
                            .lineLimit(1)
                    }
                }
            }
            .frame(width: 150, alignment: .leading)
        }
        .accessibilityLabel("Genres by month")
    }

    /// Ink for the biggest genre down to a light grey for the rest.
    static func shades(_ count: Int) -> [Color] {
        let all = [Palette.ink, Palette.played, Palette.ink2, Color(white: 0.55), Palette.ink3, Color(white: 0.8)]
        return Array(all.prefix(max(count, 0)))
    }
}

/// One earlier year: when, how long, and the albums it held.
private struct EarlierYearRow: View {
    let year: ListeningStats.EarlierYear
    let library: LoadedLibrary
    let covers: CoverStore

    var body: some View {
        HStack(alignment: .center, spacing: 18) {
            VStack(alignment: .leading, spacing: 2) {
                Text(String(year.year))
                    .font(Typeface.display(30))
                Text((year.yearsAgo == 1 ? "A year ago" : "\(year.yearsAgo) years ago").uppercased())
                    .font(Typeface.mono(9.5))
                    .foregroundStyle(Palette.ink2)
                Text("\(StatisticsReport.hours(year.seconds)) H")
                    .font(Typeface.mono(9.5))
                    .foregroundStyle(Palette.ink3)
            }
            .frame(width: 120, alignment: .leading)
            ForEach(year.albums) { album in
                HStack(spacing: 10) {
                    StatsCover(album: album, library: library, covers: covers, size: 52)
                        .frame(width: 52, height: 52)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(album.title)
                            .font(.callout.weight(.semibold))
                        Text((album.artist ?? "").uppercased())
                            .font(Typeface.mono(9))
                            .foregroundStyle(Palette.ink2)
                    }
                    .lineLimit(1)
                }
                .frame(maxWidth: 220, alignment: .leading)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 14)
    }
}

enum StatsAxis {
    static let weekdayShort = ["MON", "TUE", "WED", "THU", "FRI", "SAT", "SUN"]
}
#endif
