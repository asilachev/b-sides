import Foundation

/// The Mac library window's smallest size and how its main area's header fits (#201; Apple's
/// HIG → Windows: "choose a minimum … size … so UI elements don't overlap"). At the 900 × 600 it
/// had before, the sort chips were squeezed into a blank pill and the album grid under the shelf
/// had no room for a single card.
public enum MacWindowSize {
    /// The window's floor: the sidebar (200 pt), the inspector as it opens (340 pt) and a main
    /// area that holds the sort chips and the view switch under the title. Inside the 1,024 pt
    /// screen of CI's runner: a floor the split view can't meet beside the inspector there sent
    /// AppKit's layout round in a loop until it aborted.
    public static let minWidth = 960.0
    /// Tall enough for one row of the album grid under the shelf (`ShelfGrid`), with the chips
    /// under the title.
    public static let minHeight = 680.0
    /// The sidebar and the inspector as the window opens (`MacLibraryWindow`).
    public static let sidebarWidth = 200.0
    public static let inspectorWidth = 340.0
    /// The main area's margin either side (`ShelfLayout.macMargin`).
    public static let margin = 28.0
    /// The sort chips and the view switch side by side, at their full width (`.fixedSize()`).
    public static let sortControlWidth = 355.0
    /// The least room the kicker and the title keep beside the chips before the chips go under
    /// them.
    public static let titleRoom = 120.0

    /// Whether the main area's header stacks the chips under the title: when they wouldn't fit
    /// beside it with `titleRoom` to spare.
    public static func headerStacks(mainAreaWidth: Double) -> Bool {
        mainAreaWidth - 2 * margin < sortControlWidth + 12 + titleRoom
    }

    /// What the Mac's shelf view stacks above the album grid's cards, from the top of the
    /// window, with the chips beside the title: the header, the shelf at its 232 pt record, the
    /// A–Z rail and the grid's own head (measured in a debug run: a 600 pt tall area left the
    /// cards 103 pt, short of the 111 pt a row of the smallest covers takes).
    public static let shelfChromeHeight = 497.0
    /// What stacking the chips under the title adds to it (measured in a debug run: 960 × 680
    /// left the cards 152 pt, or 136 pt in the passes that leave out the title bar's 16 pt).
    public static let stackedHeaderExtra = 31.0
    /// The title bar's inset that some layout passes leave out of the main area's height.
    public static let titleBarSlack = 16.0

    /// The main area at the window's smallest, with the sidebar and the inspector showing.
    public static var narrowestMainArea: Double { minWidth - sidebarWidth - inspectorWidth }

    /// The album grid's room at the window's smallest.
    public static var smallestGrid: ShelfGrid {
        let stacked = headerStacks(mainAreaWidth: narrowestMainArea)
        let chrome = shelfChromeHeight + (stacked ? stackedHeaderExtra : 0)
        return ShelfGrid(width: narrowestMainArea - 2 * margin, height: minHeight - titleBarSlack - chrome)
    }
}
