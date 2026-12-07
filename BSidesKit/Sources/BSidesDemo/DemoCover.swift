import BSidesKit
import CoreGraphics
import Foundation

/// A cover for a made-up album: flat graphic art in the album's own colours (#3), drawn by
/// `GeneratedCover` (#8). The same album always gets the same cover, so screenshots don't change
/// between runs.
public struct DemoCover: Hashable, Sendable {
    public typealias Motif = GeneratedCover.Motif

    /// The drawing: Plex's colours when the album has them (background top-left, ink
    /// bottom-right, accent top-right, as `scripts/demo-library.py` writes them), else a palette
    /// picked by the album's key, as a server that sends no colours would leave it.
    public let cover: GeneratedCover

    public var motif: Motif { cover.motif }

    public init(album: PlexAlbum) {
        let motif = GeneratedCover.motif(for: album.ratingKey)
        if let plex = album.ultraBlurColors,
            let background = CoverColour(hex: plex.topLeft),
            let ink = CoverColour(hex: plex.bottomRight),
            let accent = CoverColour(hex: plex.topRight)
        {
            cover = GeneratedCover(motif: motif, background: background, ink: ink, accent: accent)
        } else {
            let palette = GeneratedCover.palettes[
                Int(StableHash.fnv1a(album.ratingKey + "/palette") % UInt64(GeneratedCover.palettes.count))]
            cover = GeneratedCover(
                motif: motif, background: palette.background, ink: palette.ink, accent: palette.accent)
        }
    }

    /// The cover as a square PNG, `size` pixels on each side.
    public func png(size: Int) throws -> Data {
        try cover.png(size: size)
    }
}
