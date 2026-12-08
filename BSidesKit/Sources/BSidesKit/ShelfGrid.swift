import Foundation

/// The grid of album cards under the Mac's shelf (frame `Mac · Shelf` → Mac Grid, #104): the
/// albums around the one in the middle of the shelf, as many as the window's width and height
/// hold, so the window has no empty band below the shelf (#95).
///
/// The middle album is in the grid's first row, and the grid moves a whole row at a time as the
/// shelf rolls, so it follows the shelf without the cards shifting on every record. Near the end
/// of the shelf it shows the last cards that fill it, the middle one further down.
public struct ShelfGrid: Equatable, Sendable {
    /// The frame's card: a 146 pt cover, its title and artist under it, 16 pt apart.
    public static let preferredCardWidth = 146.0
    /// Between cards, across and down (frame: 16 pt across, 18 pt down).
    public static let columnGap = 16.0
    public static let rowGap = 18.0
    /// Under the cover: 8 pt, the title (16 pt), 8 pt, the artist (15 pt).
    public static let textHeight = 47.0

    /// The card sizes the grid picks from to fill its area.
    public static let smallestCard = 96.0
    public static let largestCard = 200.0
    /// The smallest cover a card shrinks to in a short window, before the grid gives up.
    public static let minimumCover = 64.0

    public let columns: Int
    public let rows: Int
    /// Each card's width, and its cover's side.
    public let cardWidth: Double
    /// Between the cards across: the column gap, or more when short cards leave room over.
    public let spacing: Double

    /// The grid for an area `width` × `height` points.
    public init(width: Double, height: Double) {
        let gap = Self.columnGap
        // Cards fill the width. Of the column counts whose cards stay between 96 and 200 pt, the
        // one that leaves the least height unused under the last row wins, nudged toward the
        // frame's 146 pt card, so the grid fills the area both ways (#95).
        func side(of columns: Int) -> Double { max((width - gap * Double(columns - 1)) / Double(columns), 0) }
        func rowsFitting(_ card: Double) -> Int {
            max(Int(((height + Self.rowGap) / (card + Self.textHeight + Self.rowGap)).rounded(.down)), 0)
        }
        func unused(_ card: Double, _ rows: Int) -> Double {
            height - Double(rows) * (card + Self.textHeight + Self.rowGap) + Self.rowGap
        }
        var count = max(1, Int(((width + gap) / (Self.preferredCardWidth + gap)).rounded(.down)))
        var best: (score: Double, columns: Int)?
        for columns in 1...max(1, Int((width + gap) / (Self.smallestCard + gap))) {
            let side = side(of: columns)
            guard side >= Self.smallestCard, side <= Self.largestCard else { continue }
            let rowCount = rowsFitting(side)
            guard rowCount > 0 else { continue }
            let score = unused(side, rowCount) + 0.25 * abs(side - Self.preferredCardWidth)
            if best.map({ score < $0.score }) ?? true { best = (score, columns) }
        }
        if let best { count = best.columns }
        var card = side(of: count)
        var rowCount = rowsFitting(card)
        if rowCount == 0, height - Self.textHeight >= Self.minimumCover {
            // A short window: one row of smaller cards rather than an empty band (#95).
            card = min(card, height - Self.textHeight)
            count = max(1, Int(((width + gap) / (card + gap)).rounded(.down)))
            rowCount = 1
        }
        columns = count
        rows = rowCount
        cardWidth = card
        spacing = count > 1 ? (width - card * Double(count)) / Double(count - 1) : 0
    }

    /// How many cards show.
    public var capacity: Int { columns * rows }

    /// The cards' height.
    public var cardHeight: Double { cardWidth + Self.textHeight }

    /// The albums the grid shows for a shelf of `count` albums with `middle` in the middle: from
    /// the start of the middle album's row, as many as fit, inside the shelf. Near the end it
    /// shows the last full rows, so the grid never stands half empty when the shelf has more.
    public func window(middle: Int, count: Int) -> Range<Int> {
        guard count > 0, capacity > 0 else { return 0..<0 }
        let middle = min(max(middle, 0), count - 1)
        let start = min(middle - middle % columns, max(0, count - capacity))
        return start..<min(start + capacity, count)
    }

    /// "PORTISHEAD → SNEAKER PIMPS": the first and the last artist the grid shows, in capitals;
    /// one name when they're the same.
    public static func range(first: String, last: String) -> String {
        let a = first.uppercased()
        let b = last.uppercased()
        return a == b ? a : "\(a) → \(b)"
    }
}
