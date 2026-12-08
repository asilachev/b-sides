import BSidesKit
import CoreGraphics
import Observation
import SwiftUI

/// The covers and spine colours the shelf shows, for SwiftUI to observe (#8, #13).
///
/// `CoverCache` in BSidesKit does the work: memory, disk, the server's photo transcoder, the
/// dominant colour and the sleeve drawn for a missing cover, decoded off the main actor. This
/// keeps the covers on screen, keyed by album and size so a view can read them synchronously
/// while it draws, and the spine colour each album turned out to have when Plex sent none. The
/// shelf shows the album's colour until its cover arrives.
///
/// Each cover and each colour is observed on its own (#149): a cover arriving redraws the views
/// that show that cover, not every record, card and inspector that shows any.
@MainActor
final class CoverStore {
    /// About 30 covers at the iPhone's portrait size (810 px), more in landscape.
    static let budget = 96 * 1024 * 1024

    let cache: CoverCache
    /// A slot per cover asked for, kept when its image is let go, so a view that watches it
    /// sees the image again when it comes back.
    private var slots: [Key: Slot<CGImage>] = [:]
    /// Spine colours measured from covers, or picked for drawn ones, by album.
    private var spines: [String: Slot<CoverColour>] = [:]
    /// When each loaded cover was last used, for letting the oldest go past the budget.
    private var lastUse: [Key: UInt64] = [:]
    private var uses: UInt64 = 0
    private var bytes = 0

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

    /// One value that SwiftUI observes by itself.
    @MainActor @Observable
    final class Slot<Value> {
        var value: Value?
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
        slot(Key(album, pixels: pixels)).value
    }

    /// The album with its spine colour and ink: Plex's colour, else the one found from its
    /// cover once that has loaded (docs/design.md → The spine).
    func dressed(_ album: ShelfAlbum) -> ShelfAlbum {
        guard album.plexColour == nil, let colour = spine(album.id).value else { return album }
        return album.withSpine(colour)
    }

    /// Loads the cover unless it's loaded. A cover that can't be had now (offline) keeps its
    /// placeholder; the shelf asks again the next time the record comes into view.
    func load(_ album: ShelfAlbum, pixels: Int) async {
        let key = Key(album, pixels: pixels)
        let slot = slot(key)
        if slot.value != nil {
            touch(key)
            return
        }
        let spine = spine(album.id)
        // A colour measured in an earlier launch prints the spine before the cover decodes.
        if album.plexColour == nil, spine.value == nil, let thumb = album.thumb,
            let known = await cache.dominantColour(thumb)
        {
            spine.value = known
        }
        guard let artwork = await cache.artwork(for: album.coverSubject, pixels: pixels) else { return }
        if album.plexColour == nil, spine.value != artwork.spine {
            spine.value = artwork.spine
        }
        if slot.value == nil {
            slot.value = artwork.image
            bytes += artwork.image.bytesPerRow * artwork.image.height
        }
        touch(key)
        evict()
    }

    private func slot(_ key: Key) -> Slot<CGImage> {
        if let slot = slots[key] { return slot }
        let slot = Slot<CGImage>()
        slots[key] = slot
        return slot
    }

    private func spine(_ album: String) -> Slot<CoverColour> {
        if let slot = spines[album] { return slot }
        let slot = Slot<CoverColour>()
        spines[album] = slot
        return slot
    }

    private func touch(_ key: Key) {
        uses += 1
        lastUse[key] = uses
    }

    /// Lets the least recently used covers go until they fit the budget again, keeping at least
    /// the one just used.
    private func evict() {
        guard bytes > Self.budget else { return }
        for (key, _) in lastUse.sorted(by: { $0.value < $1.value }) {
            guard bytes > Self.budget, lastUse.count > 1 else { break }
            lastUse[key] = nil
            if let image = slots[key]?.value {
                bytes -= image.bytesPerRow * image.height
                slots[key]?.value = nil
            }
        }
    }
}
