import Observation
import os

/// What the Mac window and its shelf share (#22): the album in the middle, which the inspector
/// shows, and the search field's text, which rolls the shelf to the best match.
///
/// A reference the shelf writes into, rather than a callback: the window re-renders when the
/// album changes, but `SortedShelf` above the shelf doesn't sort the library again.
@MainActor @Observable
final class ShelfSelection {
    /// The album in the middle of the shelf.
    var album: ShelfAlbum? {
        didSet {
            #if DEBUG && os(macOS)
            // The album in the middle, by rating key only, for checking a run's rolls. Logged
            // here rather than by the window, whose body would otherwise run on every roll
            // (#149). At debug level, since it fires on every step of a scroll (#188).
            if album?.id != oldValue?.id {
                Logger(subsystem: "com.silachev.bsides", category: "mac")
                    .debug("Shelf middle: album \(self.album?.id ?? "none", privacy: .public)")
            }
            #endif
        }
    }
    /// The search field's text.
    var search = ""
    /// An album to roll to, such as the one that plays ("Go to Current Song", #86). The shelf
    /// rolls there and clears it, so a shelf that appears later still takes it.
    var rollTo: RollTo?
    /// Whether the shelf has the keyboard focus, so the menus' plain-key commands act on it
    /// (`MacCommand.isEnabled`, #96).
    var isFocused = false
    /// A key from the menus for the shelf: roll a record either way, or play the middle album
    /// (#96). The shelf acts and clears it.
    var key: Key?
    /// Whether the middle album's card is open over the shelf (#151): Space opens and closes it,
    /// as Space does Quick Look in Finder, and it follows the shelf as ← and → roll it.
    var showsCard = false
    /// Counts the requests to give the shelf the keyboard focus, as when the search field is
    /// done with: Return there hands the keys back to the shelf (#96).
    var focusRequests = 0

    struct Key: Equatable {
        enum Action: Equatable {
            /// Records to roll; negative toward the start.
            case roll(Int)
            /// Plays the album in the middle from its first track.
            case play
        }

        var action: Action
        /// Tells two presses of the same key apart.
        var serial: Int
    }

    /// Asks the shelf to act on a key from the menus.
    func press(_ action: Key.Action) {
        key = Key(action: action, serial: (key?.serial ?? 0) + 1)
    }

    struct RollTo: Equatable {
        /// The album's rating key.
        var albumID: String
        /// Where the window found it in the shelf's order (`ShelfPlaying`).
        var index: Int
        /// Tells two requests for the same album apart, so the second rolls too.
        var serial: Int
    }
}
