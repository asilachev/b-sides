import Foundation

/// The orders the shelf can stand in (docs/design.md → The shelf → Interaction: "sorts").
public enum ShelfOrder {
    /// A–Z by artist, each artist's albums by year, then by title: the way records stand in a
    /// shop's racks. Names compare as Finder does (case and accents aside, numbers by value);
    /// an album with no year goes after the artist's dated ones.
    public static func byArtist(_ albums: [PlexAlbum]) -> [PlexAlbum] {
        albums.sorted { a, b in
            let artist = sortName(a).localizedStandardCompare(sortName(b))
            if artist != .orderedSame { return artist == .orderedAscending }
            let yearA = a.year ?? Int.max
            let yearB = b.year ?? Int.max
            if yearA != yearB { return yearA < yearB }
            let title = (a.titleSort ?? a.title).localizedStandardCompare(b.titleSort ?? b.title)
            if title != .orderedSame { return title == .orderedAscending }
            return a.ratingKey < b.ratingKey
        }
    }

    /// The album artist's name; an album without one sorts as if by an empty name, first.
    private static func sortName(_ album: PlexAlbum) -> String {
        album.parentTitle ?? ""
    }
}
