import BSidesKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A cover for a made-up album: flat graphic art in the album's own colours (#3). The same album
/// always gets the same cover, so screenshots don't change between runs.
public struct DemoCover: Hashable, Sendable {
    /// The motifs a cover can have.
    public enum Motif: CaseIterable, Sendable {
        case stripes, rings, sun, split, dots, blocks
    }

    public let motif: Motif
    /// The background, then two ink colours, as 0–1 RGB.
    public let colours: [RGB]

    public struct RGB: Hashable, Sendable {
        public let red: Double
        public let green: Double
        public let blue: Double
    }

    public init(album: PlexAlbum) {
        let seed = Self.stableHash(album.ratingKey)
        motif = Motif.allCases[Int(seed % UInt64(Motif.allCases.count))]
        let corners = album.ultraBlurColors.map {
            [$0.topLeft, $0.bottomRight, $0.topRight, $0.bottomLeft]
        } ?? ["1f45c2", "eeeeef", "0e0f12", "999999"]
        colours = corners.prefix(3).map(Self.rgb(hex:))
    }

    /// The cover as a square PNG, `size` pixels on each side.
    public func png(size: Int) throws -> Data {
        let side = max(size, 1)
        guard
            let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw DemoCoverError.drawing }

        draw(in: context, side: CGFloat(side))

        let data = NSMutableData()
        guard
            let image = context.makeImage(),
            let destination = CGImageDestinationCreateWithData(
                data, UTType.png.identifier as CFString, 1, nil)
        else { throw DemoCoverError.drawing }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw DemoCoverError.drawing }
        return data as Data
    }

    private func draw(in context: CGContext, side: CGFloat) {
        let background = cgColour(colours[0])
        let ink = cgColour(colours[1])
        let accent = cgColour(colours.count > 2 ? colours[2] : colours[1])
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
    }

    private func cgColour(_ rgb: RGB) -> CGColor {
        CGColor(srgbRed: rgb.red, green: rgb.green, blue: rgb.blue, alpha: 1)
    }

    /// Six-digit hex, as Plex sends cover colours.
    static func rgb(hex: String) -> RGB {
        let value = UInt32(hex, radix: 16) ?? 0
        return RGB(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255)
    }

    /// FNV-1a: unlike `Hasher`, the same on every run, so a cover never changes.
    static func stableHash(_ text: String) -> UInt64 {
        text.utf8.reduce(0xcbf2_9ce4_8422_2325) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 }
    }
}

/// Core Graphics couldn't make the image.
public enum DemoCoverError: Error, Sendable {
    case drawing
}
