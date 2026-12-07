import Foundation

/// A spine's colour, in sRGB with each channel from 0 to 1 (docs/design.md → The shelf → The
/// spine).
public struct SpineColour: Hashable, Sendable {
    public let red: Double
    public let green: Double
    public let blue: Double

    public init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    /// Six hex digits, as Plex sends cover colours; `nil` for anything else.
    public init?(hex: String) {
        guard hex.count == 6, let value = UInt32(hex, radix: 16) else { return nil }
        red = Double((value >> 16) & 0xFF) / 255
        green = Double((value >> 8) & 0xFF) / 255
        blue = Double(value & 0xFF) / 255
    }

    /// The colour of an album's spine; `nil` when the album has no colours yet.
    ///
    /// The one place the spine colour comes from: the shelf paints the spine with it and the
    /// colour sort orders by it, so the two always agree. Today it's the top-left of Plex's
    /// cover colours, the cover's background in Plex's colours and in the demo covers; #8 makes
    /// it the cover's dominant colour.
    public static func of(_ album: Album) -> SpineColour? {
        album.coverColors.flatMap { SpineColour(hex: $0.topLeft) }
    }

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

    public init(_ colour: SpineColour) {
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
