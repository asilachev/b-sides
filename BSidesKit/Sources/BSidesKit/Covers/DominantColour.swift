import CoreGraphics

extension CoverColour {
    /// The colour that covers most of an image: what the spine is printed in when Plex sends no
    /// colours for the cover (docs/design.md → The spine, #8).
    ///
    /// The image is drawn at 24 × 24, and its pixels sorted into 512 boxes, three bits a channel.
    /// The fullest box wins, and its pixels' average is the colour, so a sleeve's flat background
    /// beats a busier motif, and the result is a colour that is really on the cover, not a muddy
    /// average of all of them. Transparent pixels don't count. `nil` for an image that can't be
    /// drawn or is all transparent.
    public static func dominant(in image: CGImage) -> CoverColour? {
        let side = 24
        guard
            let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        guard let data = context.data else { return nil }
        let pixels = data.bindMemory(to: UInt8.self, capacity: side * side * 4)

        var counts = [Int](repeating: 0, count: 512)
        var sums = [(Int, Int, Int)](repeating: (0, 0, 0), count: 512)
        for index in 0..<(side * side) {
            let alpha = Int(pixels[index * 4 + 3])
            guard alpha >= 128 else { continue }
            // Un-premultiply, so a half-transparent edge doesn't read as a darker colour.
            let red = Int(pixels[index * 4]) * 255 / alpha
            let green = Int(pixels[index * 4 + 1]) * 255 / alpha
            let blue = Int(pixels[index * 4 + 2]) * 255 / alpha
            let box = (min(red, 255) >> 5) << 6 | (min(green, 255) >> 5) << 3 | min(blue, 255) >> 5
            counts[box] += 1
            sums[box].0 += red
            sums[box].1 += green
            sums[box].2 += blue
        }
        // The first fullest box, so a tie always goes the same way.
        guard let best = counts.indices.max(by: { counts[$0] < counts[$1] || (counts[$0] == counts[$1] && $0 > $1) }),
            counts[best] > 0
        else { return nil }
        let count = Double(counts[best])
        return CoverColour(
            red: min(Double(sums[best].0) / count / 255, 1),
            green: min(Double(sums[best].1) / count / 255, 1),
            blue: min(Double(sums[best].2) / count / 255, 1))
    }
}
