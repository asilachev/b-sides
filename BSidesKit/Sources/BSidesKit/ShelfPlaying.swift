import Foundation

/// Where the album that plays sits on the shelf, for "Go to Current Song" (#86): ⌘L, a click on
/// Now Playing's cover or title, or on the mini player, rolls the shelf back to it.
///
/// The album is found as Now Playing finds its cover (`LoadedLibrary.album(id:title:artist:)`):
/// by rating key, else by title and artist, else by title. Its place is its index in the shelf's
/// current order, sorted as `SortedShelf` sorts it.
public struct ShelfPlaying: Equatable, Sendable {
    /// The album's rating key.
    public let albumID: String
    /// Its index on the shelf in the current order.
    public let index: Int

    /// The playing album on a shelf of `library` in `order`; `nil` when nothing plays or the
    /// album isn't on the shelf, which disables the command.
    public init?(_ track: PlayableTrack?, in library: LoadedLibrary, order: AlbumOrder) {
        guard let album = Self.album(of: track, in: library) else { return nil }
        guard let index = order.sorted(library.albums).firstIndex(where: { $0.id == album.id })
        else { return nil }
        albumID = album.id
        self.index = index
    }

    /// The shelf's album `track` comes from, without sorting: enough to say whether the command
    /// is available, which the menus ask on every change.
    public static func album(of track: PlayableTrack?, in library: LoadedLibrary) -> Album? {
        guard let track else { return nil }
        return library.album(id: track.albumID, title: track.album, artist: track.artist)
    }

    /// Where to roll a shelf of `ids`, in shelf order, to show `albumID`: `index` when the album
    /// is still there, else wherever it is now, as when the library refreshed in between.
    public static func index(of albumID: String, near index: Int, in ids: [String]) -> Int? {
        if ids.indices.contains(index), ids[index] == albumID { return index }
        return ids.firstIndex(of: albumID)
    }
}
