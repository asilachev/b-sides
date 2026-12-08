import Foundation

/// The Mac library window's smallest size (#201; Apple's HIG → Windows: "choose a minimum size
/// … so UI elements don't overlap"). At the 900 × 600 it had before, the sort chips were squeezed
/// into a blank pill and the album grid under the shelf had no room for a single card.
public enum MacWindowSize {
    /// The window's floor, whatever shows.
    public static let minWidth = 900.0
    /// Tall enough for one row of the album grid under the shelf (`ShelfGrid`).
    public static let minHeight = 640.0
    /// The main area's narrowest: the 28 pt margins, the sort chips and the view switch at their
    /// full width (about 355 pt), and room for the title "Shelf" beside them (about 85 pt). The
    /// sidebar's and the inspector's own minimums (200 and 300 pt) add to it while they show, so
    /// the window grows its floor with them: 1,020 pt with both, inside a 1,024 pt screen.
    public static let mainAreaMinWidth = 520.0
    /// What the Mac's shelf view stacks above the album grid's cards, from the top of the
    /// window: the header, the shelf at its 232 pt record, the A–Z rail and the grid's own head
    /// (measured in a debug run: a 600 pt tall area left the cards 103 pt, short of the 111 pt
    /// a row of the smallest covers takes).
    public static let shelfChromeHeight = 497.0
    /// The main area's margin either side (`ShelfLayout.macMargin`).
    public static let margin = 28.0

    /// The album grid's room at the window's smallest.
    public static var smallestGrid: ShelfGrid {
        ShelfGrid(width: mainAreaMinWidth - 2 * margin, height: minHeight - shelfChromeHeight)
    }
}
