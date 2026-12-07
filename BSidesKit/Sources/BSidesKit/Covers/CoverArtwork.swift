import CoreGraphics

/// What a view needs to know about an album to show its cover and print its spine (#8).
public struct CoverSubject: Hashable, Sendable {
    /// The album's rating key: picks a missing cover's motif and colour.
    public var id: String
    /// The cover's path on the server, if the album has one.
    public var thumb: String?
    public var artist: String
    public var title: String
    /// Plex's colour for the cover (`SpineColour.pick`), when the server sent one.
    public var plexColour: CoverColour?

    public init(id: String, thumb: String?, artist: String, title: String, plexColour: CoverColour?) {
        self.id = id
        self.thumb = thumb
        self.artist = artist
        self.title = title
        self.plexColour = plexColour
    }
}

/// An album's cover and the colour its spine is printed in.
public struct CoverArtwork: Sendable {
    public var image: CGImage
    /// Plex's colour, else the cover's dominant colour, else (for a drawn cover) the colour it
    /// was drawn in (docs/design.md → The spine).
    public var spine: CoverColour
    /// The cover was drawn on the device because the album has none.
    public var isGenerated: Bool
}

extension CoverCache {
    /// The album's cover at `pixels`, or a sleeve drawn in the album's colour when it has none
    /// or the server lost it; `nil` when the cover can't be had right now (offline), so the view
    /// keeps its placeholder and asks again later.
    public func artwork(for subject: CoverSubject, pixels: Int) async -> CoverArtwork? {
        switch await cover(subject.thumb, pixels: pixels) {
        case .found(let image, let dominant):
            let spine = subject.plexColour ?? dominant ?? SpineColour.generated(for: subject.id)
            return CoverArtwork(image: image, spine: spine, isGenerated: false)
        case .missing:
            let colour = subject.plexColour ?? SpineColour.generated(for: subject.id)
            let sleeve = GeneratedCover.missing(
                id: subject.id, colour: colour, artist: subject.artist, title: subject.title)
            guard let image = await Self.draw(sleeve, pixels: pixels) else { return nil }
            return CoverArtwork(image: image, spine: colour, isGenerated: true)
        case .unavailable:
            return nil
        }
    }

    @concurrent
    private static func draw(_ cover: GeneratedCover, pixels: Int) async -> CGImage? {
        cover.image(size: pixels)
    }
}
