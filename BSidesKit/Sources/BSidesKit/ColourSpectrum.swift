import Foundation

extension SpineColour {
    /// The colour the colour sort orders an album by: its spine's colour as the library knows
    /// it, Plex's (`pick`); `nil` when Plex sent none (#14).
    ///
    /// The shelf prints a spine with no Plex colour in the cover's dominant colour once the cover
    /// loads (#8), but that colour isn't in the library yet, so such albums sort after the rest.
    public static func of(_ album: Album) -> CoverColour? {
        pick(plex: album.coverColors, dominant: nil)
    }
}

extension CoverColour {
    /// Rec. 601 luma, as `SpineInk` uses.
    public var luma: Double { 0.299 * red + 0.587 * green + 0.114 * blue }

    /// The strongest channel minus the weakest: 0 for a grey, 1 for a pure hue.
    public var chroma: Double { max(red, green, blue) - min(red, green, blue) }

    /// The hue in degrees, 0 ..< 360, red at 0 (the HSV/HSL hue); 0 for a grey.
    public var hue: Double {
        let high = max(red, green, blue)
        let c = chroma
        guard c > 0 else { return 0 }
        let sector: Double
        if high == red {
            sector = ((green - blue) / c).truncatingRemainder(dividingBy: 6)
        } else if high == green {
            sector = (blue - red) / c + 2
        } else {
            sector = (red - green) / c + 4
        }
        let degrees = sector * 60
        return degrees < 0 ? degrees + 360 : degrees
    }
}

/// Where a spine colour stands in the colour sort, which makes the shelf a spectrum
/// (docs/design.md → The shelf → Colour sort, #14).
///
/// - **Colours first, by hue,** starting at orange (20°) and running through yellow, green,
///   cyan, blue, violet and magenta round to red, so the reds either side of 0° stand together.
/// - **Then the greys,** from white to black: a colour whose chroma is under 0.12, or whose
///   strongest channel is under 0.16 (a near-black, whatever its tint), reads as grey on a
///   spine, and scattering those through the hues would break the spectrum up.
/// - Albums with no colour go last, and equal places fall back to A–Z (`AlbumOrder`).
public struct SpectrumPlace: Comparable, Sendable {
    /// Below this chroma a colour counts as grey.
    public static let greyChroma = 0.12
    /// Below this brightness (the strongest channel) a colour counts as near-black.
    public static let nearBlack = 0.16
    /// The hue the spectrum starts at, in degrees: orange, so the reds stand together at its end.
    public static let startHue = 20.0

    /// 0 for a colour, 1 for a grey.
    let group: Int
    /// Along the group: degrees from `startHue` for a colour, darkness (1 − luma) for a grey.
    let rank: Double

    public init(_ colour: CoverColour) {
        let isGrey = colour.chroma < Self.greyChroma
            || max(colour.red, colour.green, colour.blue) < Self.nearBlack
        if isGrey {
            group = 1
            rank = 1 - colour.luma
        } else {
            group = 0
            let degrees = colour.hue - Self.startHue
            rank = degrees < 0 ? degrees + 360 : degrees
        }
    }

    /// Whether the colour reads as grey and stands with the greys after the hues.
    public var isGrey: Bool { group == 1 }

    public static func < (a: SpectrumPlace, b: SpectrumPlace) -> Bool {
        a.group != b.group ? a.group < b.group : a.rank < b.rank
    }
}
