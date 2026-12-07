import BSidesKit
import CoreGraphics
import Foundation
import ImageIO
import Observation
import SwiftUI

/// Album covers, loaded from the library at the size the shelf draws them and kept in memory.
/// The shelf shows a coloured placeholder until a cover arrives (#13).
///
/// The cache holds the most recently asked-for covers up to a budget in bytes, so rolling
/// through a library of thousands of albums doesn't keep every cover; a disk cache comes with
/// the library cache (#7).
@MainActor @Observable
final class CoverStore {
    /// About 30 covers at the iPhone's portrait size (810 px), more in landscape.
    static let budget = 96 * 1024 * 1024

    private let library: any PlexLibrary
    private var images: [Key: CGImage] = [:]
    @ObservationIgnored private var recent: [Key] = []
    @ObservationIgnored private var loading: Set<Key> = []
    @ObservationIgnored private var bytes = 0

    struct Key: Hashable {
        let thumb: String
        let pixels: Int
    }

    init(library: any PlexLibrary) {
        self.library = library
    }

    /// The cover, if it's loaded.
    func image(_ thumb: String, pixels: Int) -> CGImage? {
        images[Key(thumb: thumb, pixels: pixels)]
    }

    /// Loads the cover unless it's loaded or on its way. A cover that fails to load keeps its
    /// placeholder; the shelf asks again the next time the record comes into view.
    func load(_ thumb: String, pixels: Int) async {
        let key = Key(thumb: thumb, pixels: pixels)
        if images[key] != nil {
            touch(key)
            return
        }
        guard !loading.contains(key) else { return }
        loading.insert(key)
        defer { loading.remove(key) }
        guard let image = await Self.decode(library: library, thumb: thumb, pixels: pixels) else {
            return
        }
        images[key] = image
        bytes += image.bytesPerRow * image.height
        touch(key)
        evict()
    }

    private func touch(_ key: Key) {
        recent.removeAll { $0 == key }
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

    /// Fetches and decodes off the main actor, so rolling the shelf never waits for a PNG.
    @concurrent
    private static func decode(library: any PlexLibrary, thumb: String, pixels: Int) async -> CGImage? {
        guard
            let data = try? await library.cover(thumb, size: pixels),
            let source = CGImageSourceCreateWithData(data as CFData, nil)
        else { return nil }
        let options = [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
        return CGImageSourceCreateImageAtIndex(source, 0, options)
    }
}
