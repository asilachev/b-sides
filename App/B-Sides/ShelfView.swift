import BSidesKit
import SwiftUI

/// The shelf: the library as a row of record sleeves (docs/design.md → The shelf, #13).
///
/// The middle record faces the viewer, its whole cover showing; its neighbours turn their covers
/// toward it, and the row shrinks toward the edges. Rolling, the middle record turns away and the
/// next one turns in (#85). The records stand on the background with no shadow under them: the
/// owner found the long floor shadow looked bad (docs/design.md → Taste, #95). `ShelfGeometry` places every record; this view only draws them, at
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
                ForEach(indices, id: \.self) { index in
                    ShelfRecord(
                        album: albums[index],
                        placement: geometry.record(at: Double(index) - position),
                        recordHeight: geometry.recordHeight,
                        spineWidth: geometry.recordHeight * geometry.spineShare,
                        covers: covers,
                        pixels: pixels
                    )
                    .dimmedWhenOffline(albums[index].id)
                    .task(id: CoverStore.Key(albums[index], pixels: pixels)) {
                        await covers.load(albums[index], pixels: pixels)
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
/// on every frame. A spine turning away, as the middle record's does, is narrowed to the width
/// that shows.
private struct ShelfRecord: View {
    let album: ShelfAlbum
    let placement: ShelfRecordPlacement
    /// The middle record's height and its spine's full width, which the cover and spine are
    /// drawn at.
    let recordHeight: Double
    let spineWidth: Double
    /// Read here, not in the shelf, so a cover or a spine colour arriving redraws only its own
    /// record (#149).
    let covers: CoverStore
    let pixels: Int

    var body: some View {
        let album = covers.dressed(album)
        let cover = covers.image(album, pixels: pixels)
        let h = recordHeight
        let scale = placement.scale
        ZStack {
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
            // The middle record's spine is turned away: nothing of it shows.
            if placement.spineWidth > 0.25, spineWidth > 0 {
                SpineFace(album: album, width: spineWidth, height: h)
                    .scaleEffect(x: placement.spineWidth / spineWidth, y: scale)
                    .offset(x: placement.x)
            }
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
            // Drawn, not laid out: three texts in a stack on each of twenty spines made up a
            // good part of building a shelf, which every change of place does (#156). The same
            // line as the stack it replaces: the artist first, the title cut short before it,
            // the year at the foot.
            Canvas { context, size in
                let line = CGSize(width: size.height, height: size.width)
                context.translateBy(x: size.width, y: 0)
                context.rotate(by: .degrees(90))
                func resolve(_ text: Text) -> GraphicsContext.ResolvedText {
                    context.resolve(text.foregroundStyle(ink))
                }
                let artistStyle = { (t: Text) in t.font(.system(size: text, weight: .bold)).tracking(0.5 * text / 7.56) }
                let titleStyle = { (t: Text) in t.font(.system(size: text)) }
                let artist = resolve(artistStyle(Text(album.artist.uppercased())))
                let title = resolve(titleStyle(Text(album.title)))
                let year = album.year.map {
                    resolve(Text(String($0)).font(Typeface.mono(0.84 * text, relativeTo: nil)))
                }
                let unbounded = CGSize(width: CGFloat.infinity, height: line.height)
                let room = line.width - 2 * inset
                let yearSize = year?.measure(in: unbounded) ?? .zero
                let gap = 0.6 * text
                // The spacer before the year keeps at least `text`.
                let beforeYear = text + (year == nil ? 0 : gap + yearSize.width)
                let artistSize = artist.measure(in: unbounded)
                let artistWidth = max(0, min(artistSize.width, room - beforeYear))
                let titleWidth = max(0, min(title.measure(in: unbounded).width, room - artistWidth - gap - beforeYear))
                // A text too long for its room ends in an ellipsis, as a one-line Text does; the
                // canvas only clips, so the cut is found here, by halves.
                func fitted(_ string: String, _ style: (Text) -> Text, _ resolved: GraphicsContext.ResolvedText, width: Double)
                    -> GraphicsContext.ResolvedText
                {
                    guard resolved.measure(in: unbounded).width > width + 0.5 else { return resolved }
                    let characters = Array(string)
                    var low = 0, high = characters.count, best = resolve(style(Text("…")))
                    while low < high {
                        let mid = (low + high + 1) / 2
                        let candidate = resolve(style(Text(String(characters[..<mid]).trimmingCharacters(in: .whitespaces) + "…")))
                        if candidate.measure(in: unbounded).width <= width + 0.5 {
                            best = candidate
                            low = mid
                        } else {
                            high = mid - 1
                        }
                    }
                    return best
                }
                func draw(_ text: GraphicsContext.ResolvedText, x: Double, width: Double, height: Double, opacity: Double) {
                    guard width > 0.5 else { return }
                    var context = context
                    context.opacity = opacity
                    context.draw(text, in: CGRect(x: x, y: (line.height - height) / 2, width: width, height: height))
                }
                draw(
                    fitted(album.artist.uppercased(), artistStyle, artist, width: artistWidth),
                    x: inset, width: artistWidth, height: artistSize.height, opacity: 1)
                draw(
                    fitted(album.title, titleStyle, title, width: titleWidth),
                    x: inset + artistWidth + gap, width: titleWidth, height: artistSize.height, opacity: 0.8)
                if let year {
                    draw(year, x: line.width - inset - yearSize.width, width: yearSize.width, height: yearSize.height, opacity: 0.55)
                }
            }
        }
        .frame(width: width, height: height)
        .overlay {
            Rectangle().strokeBorder(.black.opacity(0.12), lineWidth: 0.5)
        }
        .clipped()
    }
}
