import BSidesKit
import CoreGraphics
import Observation
import SwiftUI

/// The covers and spine colours the shelf shows, for SwiftUI to observe (#8, #13).
///
/// `CoverCache` in BSidesKit does the work: memory, disk, the server's photo transcoder, the
/// dominant colour and the sleeve drawn for a missing cover. This keeps the covers on screen,
/// keyed by album and size so a view can read them synchronously while it draws, and the spine
/// colour each album turned out to have when Plex sent none. The shelf shows the album's colour
/// until its cover arrives.
@MainActor @Observable
final class CoverStore {
    /// About 30 covers at the iPhone's portrait size (810 px), more in landscape.
    static let budget = 96 * 1024 * 1024

    let cache: CoverCache
    private var images: [Key: CGImage] = [:]
    /// Spine colours measured from covers, or picked for drawn ones, by album.
    private var spines: [String: CoverColour] = [:]
    @ObservationIgnored private var recent: [Key] = []
    @ObservationIgnored private var bytes = 0

    struct Key: Hashable {
        let album: String
        let thumb: String?
        let pixels: Int

        init(_ album: ShelfAlbum, pixels: Int) {
            self.album = album.id
            thumb = album.thumb
            self.pixels = pixels
        }
    }

    init(cache: CoverCache) {
        self.cache = cache
    }

    /// Covers from `library`, cached on disk in `server`'s own folder under Caches (thumb paths
    /// are only unique on one server).
    convenience init(library: any PlexLibrary, server: String) {
        self.init(cache: CoverCache(library: library, directory: try? CoverCache.defaultDirectory(server: server)))
    }

    /// The cover, if it's loaded.
    func image(_ album: ShelfAlbum, pixels: Int) -> CGImage? {
        images[Key(album, pixels: pixels)]
    }

    /// The album with its spine colour and ink: Plex's colour, else the one found from its
    /// cover once that has loaded (docs/design.md → The spine).
    func dressed(_ album: ShelfAlbum) -> ShelfAlbum {
        guard album.plexColour == nil, let colour = spines[album.id] else { return album }
        return album.withSpine(colour)
    }

    /// Loads the cover unless it's loaded. A cover that can't be had now (offline) keeps its
    /// placeholder; the shelf asks again the next time the record comes into view.
    func load(_ album: ShelfAlbum, pixels: Int) async {
        let key = Key(album, pixels: pixels)
        if images[key] != nil {
            touch(key)
            return
        }
        // A colour measured in an earlier launch prints the spine before the cover decodes.
        if album.plexColour == nil, spines[album.id] == nil, let thumb = album.thumb,
            let known = await cache.dominantColour(thumb)
        {
            spines[album.id] = known
        }
        guard let artwork = await cache.artwork(for: album.coverSubject, pixels: pixels) else { return }
        if album.plexColour == nil, spines[album.id] != artwork.spine {
            spines[album.id] = artwork.spine
        }
        if images[key] == nil {
            images[key] = artwork.image
            bytes += artwork.image.bytesPerRow * artwork.image.height
        }
        touch(key)
        evict()
    }

    private func touch(_ key: Key) {
        if let index = recent.lastIndex(of: key) { recent.remove(at: index) }
        recent.append(key)
    }

    private func evict() {
        while bytes > Self.budget, recent.count > 1 {
            let oldest = recent.removeFirst()
            if let image = images.removeValue(forKey: oldest) {
                bytes -= image.bytesPerRow * image.height
            }
        }
    }
}
