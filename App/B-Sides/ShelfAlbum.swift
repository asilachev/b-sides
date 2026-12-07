import BSidesKit
import SwiftUI

/// An album as the shelf draws it: the text on its spine and below the shelf, and its colours.
struct ShelfAlbum: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let artist: String
    let year: Int?
    let trackCount: Int?
    let genre: String?
    /// The cover's address on the server, for `PlexLibrary.cover`.
    let thumb: String?
    /// The spine's colour: the cover's own (docs/design.md → The shelf → The spine).
    let spine: RGB
    let ink: SpineInk

    struct RGB: Hashable, Sendable {
        let red: Double
        let green: Double
        let blue: Double

        var color: Color { Color(red: red, green: green, blue: blue) }

        /// Six-digit hex, as Plex sends cover colours.
        init?(hex: String) {
            guard hex.count == 6, let value = UInt32(hex, radix: 16) else { return nil }
            red = Double((value >> 16) & 0xFF) / 255
            green = Double((value >> 8) & 0xFF) / 255
            blue = Double(value & 0xFF) / 255
        }

        init(red: Double, green: Double, blue: Double) {
            self.red = red
            self.green = green
            self.blue = blue
        }
    }

    /// A neutral grey for an album Plex has no colours for yet (#8 computes them).
    static let unknownColour = RGB(red: 0.6, green: 0.61, blue: 0.63)

    init(_ album: PlexAlbum) {
        self.init(Album(album))
    }

    init(_ album: Album) {
        id = album.id
        title = album.title
        artist = album.artistName ?? "Unknown Artist"
        year = album.year
        trackCount = album.trackCount
        genre = album.genres.first
        thumb = album.thumb
        // The colour the colour sort orders by, so the spectrum matches the spines (#14).
        let colour = SpineColour.of(album).map { RGB(red: $0.red, green: $0.green, blue: $0.blue) }
            ?? Self.unknownColour
        spine = colour
        ink = SpineInk(red: colour.red, green: colour.green, blue: colour.blue)
    }
}

extension SpineInk {
    /// #0E0F12 on light spines, white on dark ones.
    var color: Color {
        switch self {
        case .dark: Color(red: 14 / 255, green: 15 / 255, blue: 18 / 255)
        case .light: .white
        }
    }
}
