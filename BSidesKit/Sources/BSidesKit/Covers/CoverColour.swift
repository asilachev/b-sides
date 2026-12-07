import Foundation

/// A colour taken from a cover, or made for one: 0–1 sRGB (#8).
public struct CoverColour: Hashable, Codable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double

    public init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    /// Six-digit hex without `#`, as Plex sends cover colours; `nil` for anything else.
    public init?(hex: String) {
        guard hex.count == 6, hex.allSatisfy(\.isHexDigit), let value = UInt32(hex, radix: 16) else {
            return nil
        }
        red = Double((value >> 16) & 0xFF) / 255
        green = Double((value >> 8) & 0xFF) / 255
        blue = Double(value & 0xFF) / 255
    }

    /// Six-digit lower-case hex without `#`.
    public var hex: String {
        func byte(_ channel: Double) -> Int { Int((min(max(channel, 0), 1) * 255).rounded()) }
        return String(format: "%02x%02x%02x", byte(red), byte(green), byte(blue))
    }

    /// The ink printed on a spine of this colour (docs/design.md → The spine).
    public var ink: SpineInk { SpineInk(red: red, green: green, blue: blue) }

    /// This colour moved `amount` (0–1) of the way to `other`.
    public func mixed(with other: CoverColour, amount: Double) -> CoverColour {
        CoverColour(
            red: red + (other.red - red) * amount,
            green: green + (other.green - green) * amount,
            blue: blue + (other.blue - blue) * amount)
    }

    /// The design's ink, #0E0F12.
    public static let inkDark = CoverColour(red: 14 / 255, green: 15 / 255, blue: 18 / 255)
    /// The design's background, #F2F3F4: white ink that still looks printed.
    public static let inkLight = CoverColour(red: 242 / 255, green: 243 / 255, blue: 244 / 255)
}

extension SpineInk {
    /// The ink as a colour: #0E0F12, or #F2F3F4 for "white" on a printed sleeve.
    public var colour: CoverColour {
        switch self {
        case .dark: .inkDark
        case .light: .inkLight
        }
    }
}

/// Which colour an album's spine is printed in (docs/design.md → The spine, #8).
public enum SpineColour {
    /// Plex's colour when the server sends one, else the cover's dominant colour.
    ///
    /// Of Plex's four `UltraBlurColors` corners the spine takes the top-left alone, not a blend:
    /// it is the cover's background in the corner where a sleeve's lettering usually starts, and
    /// averaging corners that differ (a navy sleeve with an orange sun) gives a brown that is
    /// nowhere on the cover. The design's spines are the covers' background colours too.
    public static func pick(plex: CoverColors?, dominant: CoverColour?) -> CoverColour? {
        plex.flatMap { CoverColour(hex: $0.topLeft) } ?? dominant
    }

    /// The same choice from Plex's wire type.
    public static func pick(plex: PlexUltraBlurColors?, dominant: CoverColour?) -> CoverColour? {
        plex.flatMap { CoverColour(hex: $0.topLeft) } ?? dominant
    }

    /// A colour for an album with neither Plex's colours nor a cover: one of the printed-sleeve
    /// backgrounds, picked by the album's key so it never changes between launches.
    public static func generated(for id: String) -> CoverColour {
        let palette = GeneratedCover.palettes[Int(StableHash.fnv1a(id) % UInt64(GeneratedCover.palettes.count))]
        return palette.background
    }
}

/// FNV-1a: unlike `Hasher`, the same on every run, so a generated cover or colour never changes.
public enum StableHash {
    public static func fnv1a(_ text: String) -> UInt64 {
        text.utf8.reduce(0xcbf2_9ce4_8422_2325) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 }
    }
}
