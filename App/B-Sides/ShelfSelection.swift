import Observation

/// What the Mac window and its shelf share (#22): the album in the middle, which the inspector
/// shows, and the search field's text, which rolls the shelf to the best match.
///
/// A reference the shelf writes into, rather than a callback: the window re-renders when the
/// album changes, but `SortedShelf` above the shelf doesn't sort the library again.
@MainActor @Observable
final class ShelfSelection {
    /// The album in the middle of the shelf.
    var album: ShelfAlbum?
    /// The search field's text.
    var search = ""
    /// Whether the album shows under the shelf too; not while the inspector shows it.
    var showsCaption = true
}
