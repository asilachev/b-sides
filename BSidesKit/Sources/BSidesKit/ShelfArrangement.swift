import Foundation

/// A shelf's albums in one order, with everything the shelf, the grid and the list read from
/// them (#149): the A–Z index for an A–Z shelf, the list view's rows and the search field's
/// folded names. It's worked out once for each part of the library and each order, and the app
/// keeps it (`ShelfCache`), so a switch of artist, genre, sort or view doesn't sort, map or fold
/// 10,000 albums again while SwiftUI draws.
public struct ShelfArrangement: Sendable {
    public let order: AlbumOrder
    /// The albums in `order`.
    public let albums: [Album]
    /// The A–Z index, only for the A–Z order: the design draws the bar only there (#14).
    public let index: ShelfIndex?
    /// The list view's rows, in `order` (#108).
    public let rows: [AlbumRow]
    /// The search field's names, in `order` (#22).
    public let search: ShelfSearch.Index

    public init(_ albums: [Album], order: AlbumOrder) {
        self.order = order
        let sorted = order.sorted(albums)
        self.albums = sorted
        index = order == .artist ? ShelfIndex(albums: sorted) : nil
        rows = sorted.map(AlbumRow.init)
        search = ShelfSearch.Index(rows.map { (artist: $0.artist, title: $0.title) })
    }
}
