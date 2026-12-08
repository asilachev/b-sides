import BSidesKit

/// The shelves the app has arranged lately, and the sidebar's parts of the library, kept across
/// view updates (#149).
///
/// A view's body runs many times; sorting, mapping and filtering 10,000 albums in it made every
/// switch of artist, genre, sort or view lag. Here each part of the library is arranged once per
/// order, so going back to a shelf, a sort or a view finds it ready, and a part keeps the same
/// array, so SwiftUI sees the same albums and doesn't compare them one by one.
///
/// It goes by the arrays' storage, not their contents: a library that loads again is a new
/// array, so it's arranged again, and an entry keeps its array alive so the storage can't be
/// reused for another while it's here.
@MainActor
final class ShelfCache {
    static let shared = ShelfCache()

    /// A part of the library in one order, as the shelf draws it.
    nonisolated struct Shelf: Sendable {
        let arrangement: ShelfArrangement
        /// `arrangement.albums` as the shelf, the grid and the cards draw them.
        let albums: [ShelfAlbum]

        init(_ albums: [Album], order: AlbumOrder) {
            arrangement = ShelfArrangement(albums, order: order)
            self.albums = arrangement.albums.map(ShelfAlbum.init)
        }
    }

    /// The whole library in five orders, and the last few artists' and genres' shelves.
    static let capacity = 16

    private struct Entry {
        let source: [Album]
        let order: AlbumOrder
        let shelf: Shelf
    }

    /// The most recently used last.
    private var entries: [Entry] = []

    /// The parts of the library the sidebar chose, by the artist's or the tag's id, for the
    /// library `LibraryBrowse` grouped.
    private var parts: [String: [Album]] = [:]
    private var partsSource: [Album] = []

    /// `albums` in `order`, arranged now unless it was lately.
    func shelf(_ albums: [Album], order: AlbumOrder) -> Shelf {
        if let index = entries.lastIndex(where: { $0.order == order && Self.isSame($0.source, albums) }) {
            let entry = entries.remove(at: index)
            entries.append(entry)
            return entry.shelf
        }
        let shelf = Shelf(albums, order: order)
        add(Entry(source: albums, order: order, shelf: shelf))
        return shelf
    }

    /// Arranges `albums` in the orders not arranged yet, off the main actor, so the first click
    /// on another sort finds it ready too (#149).
    func prepare(_ albums: [Album]) async {
        open(albums)
        let missing = AlbumOrder.allCases.filter { order in
            !entries.contains { $0.order == order && Self.isSame($0.source, albums) }
        }
        guard !albums.isEmpty, !missing.isEmpty else { return }
        let shelves = await Self.arrange(albums, in: missing)
        for (order, shelf) in zip(missing, shelves)
        where !entries.contains(where: { $0.order == order && Self.isSame($0.source, albums) }) {
            // Behind the shelves in use, so preparing never pushes out what's on screen.
            add(Entry(source: albums, order: order, shelf: shelf), asOldest: true)
        }
    }

    /// Notes the library on the shelf. A new one, such as the same library loaded again or
    /// another server's, lets go of the last one's shelves and parts, which nothing shows any
    /// more, so they don't hold on to its memory.
    func open(_ library: [Album]) {
        guard !Self.isSame(self.library, library) else { return }
        self.library = library
        entries.removeAll { !Self.isSame($0.source, library) }
        parts = [:]
        partsSource = []
    }

    private var library: [Album] = []

    @concurrent
    nonisolated private static func arrange(_ albums: [Album], in orders: [AlbumOrder]) async -> [Shelf] {
        orders.map { Shelf(albums, order: $0) }
    }

    private func add(_ entry: Entry, asOldest: Bool = false) {
        if asOldest {
            entries.insert(entry, at: 0)
        } else {
            entries.append(entry)
        }
        if entries.count > Self.capacity { entries.removeFirst() }
    }

    /// The albums of the artist or tag with `id` in `browse`'s library, the same array each
    /// time until the library changes.
    func albums(of id: String, in browse: LibraryBrowse) -> [Album] {
        if !Self.isSame(partsSource, browse.library) {
            parts = [:]
            partsSource = browse.library
        }
        if let part = parts[id] { return part }
        let part = browse.albums(of: id)
        parts[id] = part
        return part
    }

    /// The list view's rows sorted by a column, or as they are for the shelf's order: the same
    /// array until the rows or the sort change (#108, #149).
    func rows(_ rows: [AlbumRow], sortedBy sort: AlbumListSort?) -> [AlbumRow] {
        guard let sort else { return rows }
        if let listed, listed.sort == sort, Self.isSame(listed.source, rows) { return listed.rows }
        let sorted = sort.sorted(rows)
        listed = (rows, sort, sorted)
        return sorted
    }

    private var listed: (source: [AlbumRow], sort: AlbumListSort, rows: [AlbumRow])?

    /// Whether two arrays share their storage, which `==` would find out only by comparing every
    /// element when they don't.
    private static func isSame<Element>(_ a: [Element], _ b: [Element]) -> Bool {
        guard a.count == b.count else { return false }
        return a.withUnsafeBufferPointer { a in
            b.withUnsafeBufferPointer { b in a.baseAddress == b.baseAddress }
        }
    }
}
