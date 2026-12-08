import BSidesKit
import SwiftUI

/// The shelf in the order the user chose (docs/design.md → The shelf → Interaction: "sorts",
/// #14). It sorts the library with `AlbumOrder`, builds the A–Z index when the order is A–Z,
/// and remembers the order across launches.
struct SortedShelf: View {
    let library: [Album]
    let covers: CoverStore
    var position: Double = 0
    var fling: Double = 0
    /// What the Play button under the shelf does (#43).
    var onPlay: ((ShelfAlbum) -> Void)?
    /// The Mac window's link to the shelf (#22).
    var selection: ShelfSelection?
    /// The title over the shelf: an artist's name or a genre's for a part of the library (#107).
    var title = "Shelf"

    /// The order, kept in `UserDefaults` under its raw value, which never changes (the test
    /// "The saved sort keeps its name"). An unknown value reads as A–Z.
    @AppStorage("ShelfOrder", store: StorageLocation.defaults) private var order: AlbumOrder = .artist

    var body: some View {
        // The body runs again only when the order changes: the shelf's motion lives below, in
        // ShelfScreen, so the library isn't sorted again while it rolls.
        let sorted = order.sorted(library)
        #if os(macOS)
        // The list view's rows, in the same order (#108).
        let rows = sorted.map(AlbumRow.init)
        #else
        let rows: [AlbumRow] = []
        #endif
        ShelfScreen(
            albums: sorted.map(ShelfAlbum.init), rows: rows, covers: covers, order: $order,
            // The design draws an index only for A–Z, so for the other sorts it hides (#14).
            index: order == .artist ? ShelfIndex(albums: sorted) : nil,
            position: position, fling: fling, onPlay: onPlay, selection: selection, title: title)
    }
}
