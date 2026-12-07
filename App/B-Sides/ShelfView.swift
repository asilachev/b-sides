import BSidesKit
import SwiftUI

/// The shelf: the library as a row of record sleeves (docs/design.md → The shelf, #13).
///
/// The middle record stands spine-on; its neighbours turn their covers toward it, and the row
/// shrinks toward the edges. `ShelfGeometry` places every record; this view only draws them, at
/// any fractional `position`, so the shelf rolls smoothly. Only the records that show in the
/// width are built (`ShelfGeometry.reach`), however large the library.
struct ShelfView: View {
    let albums: [ShelfAlbum]
    let geometry: ShelfGeometry
    /// The index of the album in the middle; a fraction mid-swipe.
    let position: Double
    let covers: CoverStore

    @Environment(\.displayScale) private var displayScale

    var body: some View {
        GeometryReader { proxy in
            let reach = geometry.reach(inWidth: proxy.size.width)
            let indices = ShelfWindow.indices(around: position, reach: reach, count: albums.count)
            let pixels = Int((geometry.recordHeight * displayScale).rounded())
            ZStack {
                ShelfFloor(recordHeight: geometry.recordHeight, width: proxy.size.width)
                ForEach(indices, id: \.self) { index in
                    ShelfRecord(
                        album: albums[index],
                        placement: geometry.record(at: Double(index) - position),
                        base: geometry.record(at: 0),
                        cover: albums[index].thumb.flatMap { covers.image($0, pixels: pixels) }
                    )
                    .task(id: albums[index].thumb) {
                        if let thumb = albums[index].thumb {
                            await covers.load(thumb, pixels: pixels)
                        }
                    }
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
    }
}

/// One record: its spine, and its cover turned about the hinge at the spine's inner edge.
///
/// The spine and the cover are drawn at the middle record's size and scaled into place, so
/// their contents don't change while the shelf rolls and SwiftUI doesn't lay the text out again
/// on every frame.
private struct ShelfRecord: View {
    let album: ShelfAlbum
    let placement: ShelfRecordPlacement
    /// The middle record, whose size the spine and cover are drawn at.
    let base: ShelfRecordPlacement
    let cover: CGImage?

    var body: some View {
        let h = base.size
        let scale = placement.scale
        ZStack {
            // The middle record's cover is edge-on: nothing of it shows.
            if placement.visibleCover * placement.size > 0.25 {
                let left = placement.coverSide == .left
                // The hinge, at the spine's inner edge; the cover is drawn h wide around 0.
                let hinge = placement.x + (left ? -1 : 1) * placement.spineWidth / 2
                ShelfCoverFace(album: album, image: cover, size: h, angle: placement.coverAngle, side: placement.coverSide)
                    .frame(width: h, height: h)
                    .projectionEffect(Self.projection(angle: placement.coverAngle, size: h, side: placement.coverSide))
                    .scaleEffect(scale, anchor: left ? .trailing : .leading)
                    .offset(x: hinge + (left ? -1 : 1) * h / 2)
            }
            SpineFace(album: album, width: base.spineWidth, height: h)
                .scaleEffect(scale)
                .offset(x: placement.x)
        }
        .zIndex(placement.zIndex)
    }

    private static func projection(angle: Double, size: Double, side: ShelfRecordPlacement.CoverSide) -> ProjectionTransform {
        let p = ShelfCoverProjection(angle: angle, size: size, side: side)
        var t = ProjectionTransform()
        t.m11 = p.m11
        t.m12 = p.m12
        t.m13 = p.m13
        t.m21 = p.m21
        t.m22 = p.m22
        t.m23 = p.m23
        t.m31 = p.m31
        t.m32 = p.m32
        t.m33 = p.m33
        return t
    }
}

/// A cover, flat, before it's turned: the image, or the album's colour until it loads, shaded
/// the way the design's tilt shader does it: darker the more it's turned, more at the free edge.
private struct ShelfCoverFace: View {
    let album: ShelfAlbum
    let image: CGImage?
    let size: Double
    let angle: Double
    let side: ShelfRecordPlacement.CoverSide

    /// The design's `u_shade`.
    static let shade = 0.14

    var body: some View {
        let turn = abs(sin(angle))
        let atHinge = Self.shade * turn * 0.7
        let atFree = Self.shade * turn * (0.7 + 0.6 * turn)
        ZStack {
            album.spine.color
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .interpolation(.high)
            }
            LinearGradient(
                colors: [.black.opacity(atFree), .black.opacity(atHinge)],
                startPoint: side == .left ? .leading : .trailing,
                endPoint: side == .left ? .trailing : .leading
            )
        }
        .overlay {
            Rectangle().strokeBorder(.black.opacity(0.1), lineWidth: 1)
        }
        .frame(width: size, height: size)
    }
}

/// The spine (docs/design.md → The shelf → The spine): the cover's colour, the artist in bold
/// capitals and the title at 80%, reading top to bottom, the year in the mono face at the foot,
/// a hairline edge and a soft light-to-shade gradient across its width.
struct SpineFace: View {
    let album: ShelfAlbum
    let width: Double
    let height: Double

    var body: some View {
        // Measured from the design's spines: the text starts 0.7 spine widths from the top,
        // the year is 0.84 of the text size, the gap between artist and title 0.6 of it.
        let text = min(8.2, 0.56 * width)
        let inset = 0.7 * width
        let ink = album.ink.color
        ZStack {
            album.spine.color
            LinearGradient(
                stops: [
                    .init(color: .white.opacity(0.2), location: 0),
                    .init(color: .white.opacity(0), location: 0.3),
                    .init(color: .black.opacity(0), location: 0.7),
                    .init(color: .black.opacity(0.14), location: 1),
                ],
                startPoint: .leading, endPoint: .trailing
            )
            HStack(spacing: 0.6 * text) {
                Text(album.artist.uppercased())
                    .font(.system(size: text, weight: .bold))
                    .tracking(0.5 * text / 7.56)
                    .layoutPriority(1)
                Text(album.title)
                    .font(.system(size: text))
                    .opacity(0.8)
                Spacer(minLength: text)
                if let year = album.year {
                    Text(String(year))
                        .font(.system(size: 0.84 * text, design: .monospaced))
                        .opacity(0.55)
                }
            }
            .lineLimit(1)
            .foregroundStyle(ink)
            .padding(.horizontal, inset)
            .frame(width: height, height: width)
            .rotationEffect(.degrees(90))
            .frame(width: width, height: height)
        }
        .frame(width: width, height: height)
        .overlay {
            Rectangle().strokeBorder(.black.opacity(0.12), lineWidth: 0.5)
        }
        .clipped()
    }
}

/// The soft shadow the shelf stands on, and nothing else: the dot under the middle record is
/// drawn by the screen, which knows where the shelf's foot is.
private struct ShelfFloor: View {
    let recordHeight: Double
    let width: Double

    var body: some View {
        // From the frames: an ellipse 0.84 of the width (328 of 390, 709 of 844) and 22 pt tall,
        // just under the records' foot.
        Ellipse()
            .fill(
                EllipticalGradient(
                    colors: [Color(red: 14 / 255, green: 15 / 255, blue: 18 / 255).opacity(0.12), .clear],
                    center: .center
                )
            )
            .frame(width: 0.84 * width, height: 22)
            .offset(y: recordHeight / 2 + 3)
            .zIndex(-10_000)
    }
}
