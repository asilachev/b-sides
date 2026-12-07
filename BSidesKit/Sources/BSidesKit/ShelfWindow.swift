import Foundation

/// Which records the shelf has to build: only those that show in a window of a given width, so a
/// library of thousands of albums costs no more than a few dozen records (#13).
extension ShelfGeometry {
    /// How far from the middle, in records, a record can stand and still show in a window
    /// `width` points wide with the shelf centred in it. A record shows while the part of it
    /// nearest the middle, its cover's visible edge, is inside the window.
    ///
    /// The row's width is bounded (`x` tends to `0.22 h · π / 2√c`), so a window wider than the
    /// whole row shows every record: the reach is then capped at `limit`.
    public func reach(inWidth width: Double, limit: Double = 500) -> Double {
        let half = width / 2
        guard half > 0 else { return 0 }
        // The inner edge moves outward with the offset, so the last whole record inside is found
        // by walking out; one more covers the fraction of a record mid-swipe.
        var k = 0.0
        while k < limit, abs(record(at: k + 1).coverInnerEdge) < half {
            k += 1
        }
        return min(k + 1, limit)
    }
}

/// The albums to build for a shelf: those within `reach` records of `position`.
public enum ShelfWindow {
    /// The indices of the records within `reach` of `position`, clamped to the library.
    /// `position` is the index at the middle; a fraction is mid-swipe.
    public static func indices(around position: Double, reach: Double, count: Int) -> Range<Int> {
        guard count > 0, position.isFinite, reach.isFinite else { return 0..<0 }
        let lower = Int((position - reach).rounded(.up))
        let upper = Int((position + reach).rounded(.down))
        let first = max(0, lower)
        let last = min(count - 1, upper)
        return first <= last ? first..<(last + 1) : 0..<0
    }
}
