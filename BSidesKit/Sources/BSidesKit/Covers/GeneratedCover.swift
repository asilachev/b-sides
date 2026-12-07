import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A cover drawn on the device: flat graphic art in a background, an ink and an accent colour,
/// like a printed sleeve. The demo library's covers are these (#3), and so is the cover of an
/// album whose own is missing (#8), with its artist and title printed at the foot.
///
/// The same values always draw the same pixels, so screenshots don't change between runs.
public struct GeneratedCover: Hashable, Sendable {
    /// The motifs a cover can have.
    public enum Motif: CaseIterable, Sendable {
        case stripes, rings, sun, split, dots, blocks
    }

    /// The text printed at the foot of a sleeve made for a missing cover.
    public struct Caption: Hashable, Sendable {
        public var artist: String
        public var title: String

        public init(artist: String, title: String) {
            self.artist = artist
            self.title = title
        }
    }

    public var motif: Motif
    public var background: CoverColour
    public var ink: CoverColour
    public var accent: CoverColour
    public var caption: Caption?

    public init(
        motif: Motif, background: CoverColour, ink: CoverColour, accent: CoverColour,
        caption: Caption? = nil
    ) {
        self.motif = motif
        self.background = background
        self.ink = ink
        self.accent = accent
        self.caption = caption
    }

    /// The sleeve for an album with no cover, or whose cover the server no longer has: printed in
    /// the album's colour, with its spine's ink, an accent between the two, a motif picked by the
    /// album's key and the artist and title at the foot.
    public static func missing(id: String, colour: CoverColour, artist: String, title: String) -> GeneratedCover {
        let ink = colour.ink.colour
        return GeneratedCover(
            motif: motif(for: id), background: colour, ink: ink,
            accent: colour.mixed(with: ink, amount: 0.35),
            caption: Caption(artist: artist, title: title))
    }

    /// The motif for an album, picked by its key.
    public static func motif(for id: String) -> Motif {
        Motif.allCases[Int(StableHash.fnv1a(id) % UInt64(Motif.allCases.count))]
    }

    /// Printed-sleeve palettes, picked to look designed rather than random. The same list as
    /// `scripts/demo-library.py`, whose albums carry them as Plex's colours.
    public static let palettes: [(background: CoverColour, ink: CoverColour, accent: CoverColour)] = [
        ("1f45c2", "eeeeef", "f2b33d"), ("e8dcc8", "c2412d", "1d3b53"), ("0e0f12", "f2b33d", "e8dcc8"),
        ("2f5d50", "e9c46a", "f4f1de"), ("f4f1de", "e07a5f", "3d405b"), ("6d2e46", "d5b9b2", "a26769"),
        ("264653", "2a9d8f", "e9c46a"), ("faf3dd", "5f0f40", "fb8b24"), ("3d5a80", "98c1d9", "e0fbfc"),
        ("ffe8d6", "6b705c", "cb997e"), ("14213d", "fca311", "e5e5e5"), ("bc4749", "f2e8cf", "386641"),
        ("edede9", "d6ccc2", "1f45c2"), ("8d99ae", "2b2d42", "ef233c"), ("ffcdb2", "b5838d", "6d6875"),
        ("003049", "d62828", "f77f00"),
    ].map { (CoverColour(hex: $0.0)!, CoverColour(hex: $0.1)!, CoverColour(hex: $0.2)!) }

    /// The cover as a square image, `size` pixels on each side; `nil` only if Core Graphics
    /// can't make a context.
    public func image(size: Int) -> CGImage? {
        let side = max(size, 1)
        guard
            let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        draw(in: context, side: CGFloat(side))
        return context.makeImage()
    }

    /// The cover as a square PNG, `size` pixels on each side.
    public func png(size: Int) throws -> Data {
        let data = NSMutableData()
        guard
            let image = image(size: size),
            let destination = CGImageDestinationCreateWithData(
                data, UTType.png.identifier as CFString, 1, nil)
        else { throw GeneratedCoverError.drawing }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw GeneratedCoverError.drawing }
        return data as Data
    }

    private func draw(in context: CGContext, side: CGFloat) {
        let background = cg(background)
        let ink = cg(ink)
        let accent = cg(accent)
        let whole = CGRect(x: 0, y: 0, width: side, height: side)
        context.setFillColor(background)
        context.fill(whole)

        switch motif {
        case .stripes:
            let band = side / 9
            for index in stride(from: 1, to: 9, by: 2) {
                context.setFillColor(index % 4 == 1 ? ink : accent)
                context.fill(CGRect(x: 0, y: CGFloat(index) * band, width: side, height: band))
            }
        case .rings:
            for (index, scale) in [0.8, 0.6, 0.4, 0.2].enumerated() {
                context.setFillColor(index.isMultiple(of: 2) ? ink : accent)
                let radius = side * scale / 2
                context.fillEllipse(
                    in: CGRect(x: side / 2 - radius, y: side / 2 - radius, width: radius * 2, height: radius * 2))
            }
        case .sun:
            context.setFillColor(accent)
            context.fill(CGRect(x: 0, y: 0, width: side, height: side * 0.38))
            context.setFillColor(ink)
            let radius = side * 0.26
            context.fillEllipse(
                in: CGRect(x: side / 2 - radius, y: side * 0.38 - radius * 0.4, width: radius * 2, height: radius * 2))
        case .split:
            context.setFillColor(ink)
            context.move(to: CGPoint(x: 0, y: 0))
            context.addLine(to: CGPoint(x: side, y: side))
            context.addLine(to: CGPoint(x: side, y: 0))
            context.closePath()
            context.fillPath()
            context.setFillColor(accent)
            let radius = side * 0.12
            context.fillEllipse(
                in: CGRect(x: side * 0.28 - radius, y: side * 0.72 - radius, width: radius * 2, height: radius * 2))
        case .dots:
            let step = side / 6
            for row in 0..<6 {
                for column in 0..<6 {
                    context.setFillColor((row + column).isMultiple(of: 3) ? accent : ink)
                    let radius = step * 0.28
                    let centre = CGPoint(x: (CGFloat(column) + 0.5) * step, y: (CGFloat(row) + 0.5) * step)
                    context.fillEllipse(
                        in: CGRect(x: centre.x - radius, y: centre.y - radius, width: radius * 2, height: radius * 2))
                }
            }
        case .blocks:
            context.setFillColor(ink)
            context.fill(CGRect(x: side * 0.12, y: side * 0.12, width: side * 0.46, height: side * 0.76))
            context.setFillColor(accent)
            context.fill(CGRect(x: side * 0.58, y: side * 0.12, width: side * 0.30, height: side * 0.30))
        }

        if let caption {
            drawCaption(caption, in: context, side: side, background: background, ink: ink)
        }
    }

    /// The artist in bold capitals and the title under it, on a band of the background colour at
    /// the foot, the way a sleeve prints its credits.
    private func drawCaption(
        _ caption: Caption, in context: CGContext, side: CGFloat, background: CGColor, ink: CGColor
    ) {
        let inset = side * 0.07
        let band = side * 0.26
        context.setFillColor(background)
        context.fill(CGRect(x: 0, y: 0, width: side, height: band))

        let width = side - 2 * inset
        let artistSize = side * 0.052
        let titleSize = side * 0.078
        let artist = line(
            caption.artist.uppercased(), size: artistSize, bold: true, colour: ink, kern: artistSize * 0.08,
            width: width)
        let title = line(caption.title, size: titleSize, bold: false, colour: ink, kern: 0, width: width)

        context.textMatrix = .identity
        context.textPosition = CGPoint(x: inset, y: inset + titleSize * 1.15)
        CTLineDraw(artist, context)
        context.textPosition = CGPoint(x: inset, y: inset)
        CTLineDraw(title, context)
    }

    private func line(
        _ text: String, size: CGFloat, bold: Bool, colour: CGColor, kern: CGFloat, width: CGFloat
    ) -> CTLine {
        let font = CTFontCreateUIFontForLanguage(bold ? .emphasizedSystem : .system, size, nil)
            ?? CTFontCreateWithName("Helvetica" as CFString, size, nil)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): colour,
            NSAttributedString.Key(kCTKernAttributeName as String): kern,
        ]
        let whole = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
        let ellipsis = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: attributes))
        return CTLineCreateTruncatedLine(whole, width, .end, ellipsis) ?? whole
    }

    private func cg(_ colour: CoverColour) -> CGColor {
        CGColor(srgbRed: colour.red, green: colour.green, blue: colour.blue, alpha: 1)
    }
}

/// Core Graphics couldn't make the image.
public enum GeneratedCoverError: Error, Sendable {
    case drawing
}
