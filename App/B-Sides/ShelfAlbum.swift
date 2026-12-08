import BSidesKit
import SwiftUI

/// An album as the shelf draws it: the text on its spine and below the shelf, and its colours.
/// Off the main actor, so `ShelfCache` can make 10,000 of them in the background (#149).
nonisolated struct ShelfAlbum: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let artist: String
    let year: Int?
    let trackCount: Int?
    let genre: String?
    /// The cover's address on the server, for `PlexLibrary.cover`.
    let thumb: String?
    /// The spine's colour: the cover's own (docs/design.md → The shelf → The spine). Plex's
    /// colour when the server sent one; else grey until `CoverStore` finds the cover's (#8).
    private(set) var spine: RGB
    private(set) var ink: SpineInk
    /// Plex's colour for the cover (`SpineColour.pick`), if the server sent one.
    let plexColour: CoverColour?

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

    /// A neutral grey for an album whose colour isn't known until its cover loads (#8).
    static let unknownColour = RGB(red: 0.6, green: 0.61, blue: 0.63)

    init(_ album: PlexAlbum) {
        id = album.ratingKey
        title = album.title
        artist = album.parentTitle ?? "Unknown Artist"
        year = album.year
        trackCount = album.leafCount
        genre = album.genres.first?.tag
        thumb = album.thumb
        plexColour = SpineColour.pick(plex: album.ultraBlurColors, dominant: nil)
        let colour = plexColour.map(RGB.init) ?? Self.unknownColour
        spine = colour
        ink = SpineInk(red: colour.red, green: colour.green, blue: colour.blue)
    }

    /// An album from the library cache (#7), as the shelf draws it.
    init(_ album: Album) {
        id = album.id
        title = album.title
        artist = album.artistName ?? "Unknown Artist"
        year = album.year
        trackCount = album.trackCount
        genre = album.genres.first
        thumb = album.thumb
        // The colour the colour sort orders by, so the spectrum matches the spines (#14).
        plexColour = SpineColour.of(album)
        let colour = plexColour.map(RGB.init) ?? Self.unknownColour
        spine = colour
        ink = SpineInk(red: colour.red, green: colour.green, blue: colour.blue)
    }

    /// This album with its spine printed in `colour`, and the ink that goes with it.
    func withSpine(_ colour: CoverColour) -> ShelfAlbum {
        var album = self
        album.spine = RGB(colour)
        album.ink = colour.ink
        return album
    }

    /// What `CoverCache` needs to find the cover, or to draw one.
    var coverSubject: CoverSubject {
        CoverSubject(id: id, thumb: thumb, artist: artist, title: title, plexColour: plexColour)
    }
}

nonisolated extension ShelfAlbum.RGB {
    init(_ colour: CoverColour) {
        self.init(red: colour.red, green: colour.green, blue: colour.blue)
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
