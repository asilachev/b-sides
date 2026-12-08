import Foundation

/// How the Mac's main area shows the library (frame `Mac · Shelf` → Mac Views, #108): the shelf
/// of sleeves, a grid of every album, or a list of them. The view switch beside the sort chips
/// picks one, ⌘1, ⌘2 and ⌘3 too, as Finder's View menu does for its views
/// (docs/research.md → Mac shortcuts).
///
/// Saved under its raw value, which never changes; an unknown value reads as the shelf.
public enum ShelfViewMode: String, CaseIterable, Hashable, Codable, Sendable {
    case shelf, grid, list

    /// The key the choice is saved under in `StorageLocation.defaults`.
    public static let defaultsKey = "ShelfView"

    /// The view switch's and the View menu's name.
    public var name: String {
        switch self {
        case .shelf: "Shelf"
        case .grid: "Grid"
        case .list: "List"
        }
    }
}

/// An album as a row of the list view (#108): what its columns show, from the library cache.
public struct AlbumRow: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let artist: String
    public let year: Int?
    public let genre: String?
    public let trackCount: Int?
    public let addedAt: Date?
    public let playCount: Int

    public init(_ album: Album) {
        id = album.id
        title = album.title
        artist = album.artistName ?? "Unknown Artist"
        year = album.year
        genre = album.genres.first
        trackCount = album.trackCount
        addedAt = album.addedAt
        playCount = album.playCount
    }
}

/// A column of the list view a click on its head sorts by (#108).
public enum AlbumColumn: String, CaseIterable, Hashable, Codable, Sendable {
    case title, artist, year, genre, tracks, added, plays

    /// The column's head.
    public var name: String {
        switch self {
        case .title: "Title"
        case .artist: "Artist"
        case .year: "Year"
        case .genre: "Genre"
        case .tracks: "Tracks"
        case .added: "Added"
        case .plays: "Plays"
        }
    }

    /// The way a first click sorts: names A to Z, years oldest first, the date added newest
    /// first and plays most first, as the shelf's own sorts do (`AlbumOrder`).
    public var firstAscending: Bool {
        switch self {
        case .title, .artist, .genre, .year, .tracks: true
        case .added, .plays: false
        }
    }
}

/// The list view's order (#108): the shelf's order, which the sort chips pick, until a click on a
/// column's head sorts by that column (a second click turns it round, as the Mac's tables do); a
/// click on a sort chip goes back to the shelf's order.
///
/// Ties keep the shelf's order, so albums the column calls equal stay A–Z (or in the chips'
/// order), and empty values (no year, no genre) go last either way.
public struct AlbumListSort: Hashable, Codable, Sendable {
    public var column: AlbumColumn
    public var ascending: Bool

    public init(column: AlbumColumn, ascending: Bool) {
        self.column = column
        self.ascending = ascending
    }

    /// `rows`, in the shelf's order, sorted by the column. A 10,000-album list sorts in a few
    /// tens of milliseconds: names are folded once per row, not once per comparison.
    public func sorted(_ rows: [AlbumRow]) -> [AlbumRow] {
        enum Key {
            case text(String?)
            case number(Double?)
        }
        func fold(_ text: String?) -> String? {
            AlbumOrder.sortKey(text)
        }
        let keys: [Key] = rows.map { row in
            switch column {
            case .title: .text(fold(row.title))
            case .artist: .text(fold(row.artist))
            case .genre: .text(fold(row.genre))
            case .year: .number(row.year.map(Double.init))
            case .tracks: .number(row.trackCount.map(Double.init))
            case .added: .number(row.addedAt?.timeIntervalSince1970)
            case .plays: .number(Double(row.playCount))
            }
        }
        let ascending = ascending
        let order = rows.indices.sorted { a, b in
            let ordered: Bool?
            switch (keys[a], keys[b]) {
            case (.text(let x?), .text(let y?)):
                switch x.localizedStandardCompare(y) {
                case .orderedSame: ordered = nil
                case .orderedAscending: ordered = ascending
                case .orderedDescending: ordered = !ascending
                }
            case (.number(let x?), .number(let y?)):
                ordered = x == y ? nil : (x < y) == ascending
            // Empty values last, whichever way the column sorts.
            case (.text(nil), .text(_?)), (.number(nil), .number(_?)): ordered = false
            case (.text(_?), .text(nil)), (.number(_?), .number(nil)): ordered = true
            default: ordered = nil
            }
            return ordered ?? (a < b)
        }
        return order.map { rows[$0] }
    }

    /// As it's saved: "title.ascending".
    public var savedValue: String { "\(column.rawValue).\(ascending ? "ascending" : "descending")" }

    /// From its saved value; `nil`, the shelf's order, for anything else.
    public init?(savedValue: String) {
        let parts = savedValue.split(separator: ".")
        guard parts.count == 2, let column = AlbumColumn(rawValue: String(parts[0])),
            parts[1] == "ascending" || parts[1] == "descending"
        else { return nil }
        self.init(column: column, ascending: parts[1] == "ascending")
    }

    /// The key the list's order is saved under in `StorageLocation.defaults`.
    public static let defaultsKey = "ShelfListSort"
}

/// The grid view's layout (#108): cards of the frame's style (`ShelfGrid`: a cover, the title and
/// the artist) filling the width, near the frame's 146 pt, in as many columns as fit.
public struct AlbumGridLayout: Equatable, Sendable {
    public let columns: Int
    public let cardWidth: Double
    public let spacing: Double

    /// The layout for a grid `width` points wide.
    public init(width: Double) {
        let gap = ShelfGrid.columnGap
        let preferred = ShelfGrid.preferredCardWidth
        // The column count whose cards come nearest the frame's 146 pt, within 96–200 pt.
        let near = max(1, ((width + gap) / (preferred + gap)).rounded())
        var count = Int(near)
        func side(_ columns: Int) -> Double { max((width - gap * Double(columns - 1)) / Double(columns), 0) }
        while count > 1, side(count) < ShelfGrid.smallestCard { count -= 1 }
        while side(count) > ShelfGrid.largestCard { count += 1 }
        columns = count
        cardWidth = side(count)
        spacing = gap
    }

    /// The card's height: the cover and the two lines under it.
    public var cardHeight: Double { cardWidth + ShelfGrid.textHeight }

    /// Where an arrow key moves the selection in the grid's `sections`: ← and → one card, on
    /// across the sections; ↑ and ↓ the same column a row up or down, where a section's last row
    /// may be short (then the row's last card), and nowhere past the first or the last row.
    public func step(from index: Int, _ direction: Direction, sections: [AlbumGridSection]) -> Int {
        guard let count = sections.last?.range.upperBound, count > 0 else { return 0 }
        let index = min(max(index, 0), count - 1)
        switch direction {
        case .left: return max(index - 1, 0)
        case .right: return min(index + 1, count - 1)
        case .up, .down:
            let rows = sections.flatMap { $0.rows(columns: columns) }
            guard let row = rows.firstIndex(where: { $0.contains(index) }) else { return index }
            let target = direction == .up ? row - 1 : row + 1
            guard rows.indices.contains(target) else { return index }
            let column = index - rows[row].lowerBound
            return min(rows[target].lowerBound + column, rows[target].upperBound - 1)
        }
    }

    public enum Direction: Sendable {
        case left, right, up, down
    }
}

/// The grid view's sections (#108): on an A–Z shelf, a run of albums under each initial, with the
/// letter as its head (`ShelfIndex`); in any other order, one section with no head.
public struct AlbumGridSection: Identifiable, Hashable, Sendable {
    /// The first album's index, unique even when `#` heads two runs (digits sort before A, other
    /// scripts after Z).
    public var id: Int { range.lowerBound }
    /// The letter, or `nil` for the one section of a shelf that isn't A–Z.
    public let letter: String?
    /// The albums, as indices in shelf order.
    public let range: Range<Int>

    public init(letter: String?, range: Range<Int>) {
        self.letter = letter
        self.range = range
    }

    /// The sections of a shelf of `count` albums, with `index` for an A–Z shelf.
    public static func sections(count: Int, index: ShelfIndex?) -> [AlbumGridSection] {
        guard count > 0 else { return [] }
        guard let index, index.initials.count == count else {
            return [AlbumGridSection(letter: nil, range: 0..<count)]
        }
        let marks = index.marks
        return marks.indices.map { position in
            let end = position + 1 < marks.count ? marks[position + 1].index : count
            return AlbumGridSection(letter: marks[position].letter, range: marks[position].index..<end)
        }
    }

    /// The section's rows of `columns` cards, each as the range of its albums; a row's id is its
    /// first album's index.
    public func rows(columns: Int) -> [Range<Int>] {
        let columns = max(columns, 1)
        return stride(from: range.lowerBound, to: range.upperBound, by: columns).map { start in
            start..<min(start + columns, range.upperBound)
        }
    }

    /// The first album of the row `index` sits in, which is that row's id.
    public func rowStart(of index: Int, columns: Int) -> Int {
        let columns = max(columns, 1)
        return range.lowerBound + (index - range.lowerBound) / columns * columns
    }

    /// The section `index` is in, by bisection.
    public static func section(of index: Int, in sections: [AlbumGridSection]) -> AlbumGridSection? {
        var low = 0
        var high = sections.count
        while low < high {
            let middle = (low + high) / 2
            if sections[middle].range.upperBound <= index { low = middle + 1 } else { high = middle }
        }
        return sections.indices.contains(low) && sections[low].range.contains(index) ? sections[low] : nil
    }
}
