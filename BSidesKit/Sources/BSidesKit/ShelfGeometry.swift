import Foundation

/// The shelf's geometry: where each record stands and how far its cover is turned
/// (docs/design.md → The shelf → Geometry, #12).
///
/// The middle record faces the viewer, its whole cover showing (#85). Its neighbours turn their
/// covers toward it, more the further out they are, each cover hinged at its spine's inner edge;
/// as the shelf rolls, the middle record turns away toward its side while the next one turns in
/// to face the viewer. The row shrinks toward the edges, and outer records pass behind inner
/// ones. Lengths are in points, from the middle record's height `h`; `k` is a record's distance
/// from the middle, in records.
public struct ShelfGeometry: Equatable, Sendable {
    /// How fast records shrink outward, the `c` in `1 / (1 + c k²)`.
    public static let standardFalloff = 0.0045
    /// A gentler falloff for a wide window, which shows more records.
    public static let wideFalloff = 0.0024
    /// The spine's width as a share of `h`.
    public static let standardSpineShare = 0.05
    /// A wider spine for small previews, where the text would be too small.
    public static let previewSpineShare = 0.06
    /// The perspective distance, as a multiple of the record's size.
    public static let perspective = 1.8

    /// The distance between spine centres, as a share of `h`, before scaling.
    static let spacingShare = 0.22
    /// The gap between the facing cover and the first record's cover, as a share of `h`.
    static let firstGapShare = 0.04
    /// How much more of each cover shows per record outward.
    static let visibleCoverStep = 0.035
    /// The most of a cover that ever shows.
    static let maxVisibleCover = 0.42
    /// How far either side of the cap, in records, the visible cover eases into it.
    static let capEase = 0.25

    /// The middle record's height, in points.
    public let recordHeight: Double
    /// See ``standardFalloff`` and ``wideFalloff``.
    public let falloff: Double
    /// See ``standardSpineShare`` and ``previewSpineShare``.
    public let spineShare: Double

    public init(
        recordHeight: Double,
        falloff: Double = ShelfGeometry.standardFalloff,
        spineShare: Double = ShelfGeometry.standardSpineShare
    ) {
        precondition(recordHeight >= 0, "A record can't have a negative height")
        precondition(falloff >= 0, "Records shrink outward, never grow")
        precondition(
            spineShare > 0
                && Self.spacingShare - spineShare - Self.firstGapShare >= Self.visibleCoverStep,
            "The spine must leave room for the first cover"
        )
        self.recordHeight = recordHeight
        self.falloff = falloff
        self.spineShare = spineShare
    }

    /// The middle record's height for a shelf `width` points wide: `preferred`, or less when
    /// that wouldn't leave the facing cover and the first record either side of it, spine and
    /// all, inside the width (#85).
    public static func recordHeight(
        preferred: Double, fittingWidth width: Double,
        falloff: Double = ShelfGeometry.standardFalloff,
        spineShare: Double = ShelfGeometry.standardSpineShare
    ) -> Double {
        max(min(preferred, width / span(neighbours: 1, falloff: falloff, spineShare: spineShare)), 0)
    }

    /// The middle record's height for a shelf that grows with its window, as on the Mac (#95):
    /// as tall as `height` allows, so no band is left empty below the shelf, while the width
    /// still shows `neighbours` whole records either side, up to `most`.
    ///
    /// Showing the neighbours never shrinks the records below `least`; only the hard limits do:
    /// the height, and the width the facing cover and the first record either side need, as in
    /// `recordHeight(preferred:fittingWidth:)`.
    ///
    /// - Parameters:
    ///   - height: the height the shelf may take, in points.
    ///   - shelfShare: the shelf's height for a record height of 1, with room for the dot.
    public static func recordHeight(
        fittingWidth width: Double, height: Double, shelfShare: Double,
        neighbours: Int, least: Double, most: Double,
        falloff: Double = ShelfGeometry.standardFalloff,
        spineShare: Double = ShelfGeometry.standardSpineShare
    ) -> Double {
        let byHeight = height / shelfShare
        let byFirst = width / span(neighbours: 1, falloff: falloff, spineShare: spineShare)
        let byNeighbours = width / span(neighbours: max(neighbours, 1), falloff: falloff, spineShare: spineShare)
        let wanted = min(max(byNeighbours, least), most)
        return max(min(wanted, byHeight, byFirst), 0)
    }

    /// The shelf's height for a record of height 1 in portrait and on the Mac, from the frames
    /// (340 pt for 270), with room for the dot under the middle record.
    public static let portraitShelfShare = 1.26

    /// The Mac's record height for a shelf `width` wide with `height` to grow into (#95): at
    /// least the frame's 232 pt, as tall as the height allows while four records show either
    /// side, and at most 420 pt, where a cover is as large as the inspector's twice over.
    public static func macRecordHeight(fittingWidth width: Double, height: Double, falloff: Double) -> Double {
        recordHeight(
            fittingWidth: width, height: height, shelfShare: portraitShelfShare,
            neighbours: 4, least: 232, most: 420, falloff: falloff)
    }

    /// The width a shelf of record height 1 needs to show the facing cover and `neighbours`
    /// records either side of it, spines and all.
    static func span(neighbours: Int, falloff: Double, spineShare: Double) -> Double {
        let unit = ShelfGeometry(recordHeight: 1, falloff: falloff, spineShare: spineShare)
        return 2 * unit.record(at: Double(neighbours)).spineOuterEdge
    }

    /// The record `offset` records from the middle: 0 is the middle, negative is to the left, and
    /// a fraction is a record mid-swipe. Every quantity is continuous in `offset`, so the shelf
    /// moves smoothly between snapped positions.
    ///
    /// Each record is drawn from its edges: the outer edge of its spine, away from the middle,
    /// and the inner edge of its cover, toward it. Its spine fills the outer side and its cover
    /// the rest. The middle record's spine has turned away to nothing and its cover fills the
    /// span, a whole record's width wide, facing the viewer (#85).
    public func record(at offset: Double) -> ShelfRecordPlacement {
        let k = abs(offset)
        let scale = scale(at: k)
        let size = recordHeight * scale
        let spineWidth = fullSpineWidth(at: k) * spineTurn(at: k)
        let outer = spineOuterEdge(at: k)
        let inner = coverInnerEdge(at: k)
        // From the first record out the design's shares, exactly; nearer the middle, what lies
        // between the edges.
        let visibleCover = k >= 1 ? neighbourCover(at: k)
            : (size > 0 ? min(max((outer - spineWidth - inner) / size, 0), 1) : 0)
        let side: ShelfRecordPlacement.CoverSide = offset < 0 ? .right : .left
        return ShelfRecordPlacement(
            offset: offset,
            scale: scale,
            x: (offset < 0 ? -1 : 1) * (outer - spineWidth / 2),
            size: size,
            spineWidth: spineWidth,
            visibleCover: visibleCover,
            coverAngle: Self.coverAngle(showing: visibleCover),
            coverSide: side,
            zIndex: -k
        )
    }

    /// `1 / (1 + c k²)`: 1 in the middle, smaller outward.
    func scale(at k: Double) -> Double {
        1 / (1 + falloff * k * k)
    }

    /// How fast the scale changes outward: the derivative of `1 / (1 + c k²)`.
    private func scaleSlope(at k: Double) -> Double {
        let s = scale(at: k)
        return -2 * falloff * k * s * s
    }

    /// The spine's width once it has turned to face the viewer.
    private func fullSpineWidth(at k: Double) -> Double {
        recordHeight * spineShare * scale(at: k)
    }

    /// How much of its spine a record shows, from 0 for the middle record, whose spine is turned
    /// away edge-on, to all of it from the first record out. It eases in and out
    /// (`3k² − 2k³`), so the middle record's cover starts turning with no jolt.
    func spineTurn(at k: Double) -> Double {
        guard k < 1 else { return 1 }
        return k * k * (3 - 2 * k)
    }

    /// The spine's centre, from the middle spine's centre, in the design's shelf before #85, with
    /// a spine-on record in the middle. The design spaces spine centres `0.22 h` apart, times the
    /// records' scale; integrating the scale over the distance gives `0.22 h · atan(√c k) / √c`.
    /// Each step is within 0.1 pt of the average scale of its pair, and the spines in the
    /// design's landscape frame (h = 200) are within 0.2 pt of it, twelve records out; unlike a
    /// sum of pairs, it has no kinks mid-swipe.
    func spineCentre(at k: Double) -> Double {
        let root = falloff.squareRoot()
        let distance = root > 0 ? atan(root * k) / root : k
        return Self.spacingShare * recordHeight * distance
    }

    /// How far a record's outer edge is from the middle: the spine-on shelf's (`spineCentre`)
    /// moved out by half a cover less half a spine, which makes room for the facing cover in the
    /// middle. It is half a cover in the middle, so the middle record is centred.
    private func spineOuterEdge(at k: Double) -> Double {
        spineCentre(at: k) + fullSpineWidth(at: k) / 2 + (1 - spineShare) * recordHeight / 2
    }

    /// How fast the outer edge moves outward, per record.
    private func spineOuterEdgeSlope(at k: Double) -> Double {
        Self.spacingShare * recordHeight * scale(at: k) + recordHeight * spineShare * scaleSlope(at: k) / 2
    }

    /// How far the visible edge of a record's cover, the one toward the middle, is from the
    /// middle; negative when it is past the middle, as the middle record's is.
    ///
    /// From the first record out, the cover shows `neighbourCover` of its width beside its spine.
    /// Between the middle and the first record the edge follows a cubic that starts at the facing
    /// cover's far edge, `−h/2`, moving as fast as the outer edge, so the middle record keeps its
    /// width as it starts to roll, and arrives at the first record's edge with its speed. The
    /// two records either side of the middle then keep at least the first gap, `0.04 h`, between
    /// them at every point of a roll: the cover turning away never overlaps the one turning in.
    private func coverInnerEdge(at k: Double) -> Double {
        if k >= 1 {
            return spineOuterEdge(at: k) - fullSpineWidth(at: k) - neighbourCover(at: k) * recordHeight * scale(at: k)
        }
        let start = -recordHeight / 2
        let startSlope = spineOuterEdgeSlope(at: 0)
        let end = coverInnerEdge(at: 1)
        let endSlope = spineOuterEdgeSlope(at: 1)
            - recordHeight * spineShare * scaleSlope(at: 1)
            - recordHeight * (Self.visibleCoverStep * scale(at: 1) + neighbourCover(at: 1) * scaleSlope(at: 1))
        // A cubic Hermite curve on [0, 1].
        let k2 = k * k
        let k3 = k2 * k
        return (2 * k3 - 3 * k2 + 1) * start + (k3 - 2 * k2 + k) * startSlope
            + (-2 * k3 + 3 * k2) * end + (k3 - k2) * endSlope
    }

    /// The share of a cover's width that shows from the first record out: what the spacing
    /// leaves the first record after its spine and the gap, a little more per record outward, at
    /// most 0.42.
    ///
    /// Between whole records it changes without a jolt in how fast the cover turns: it eases
    /// into the cap over a quarter record either side. Whole positions keep the design's values.
    func neighbourCover(at k: Double) -> Double {
        let first = Self.spacingShare - spineShare - Self.firstGapShare
        let step = Self.visibleCoverStep
        let cap = Self.maxVisibleCover
        let capStart = 1 + (cap - first) / step
        let ease = Self.capEase
        if k <= capStart - ease {
            return first + step * (k - 1)
        }
        if k >= capStart + ease {
            return cap
        }
        // Meets the line and the cap with the slope of each.
        let rest = capStart + ease - k
        return cap - step * rest * rest / (4 * ease)
    }

    /// The angle `a`, in radians, that shows `r` of a cover hinged at one edge, seen in
    /// perspective: it solves `r = d cos a / (d + sin a)` with `d` = 1.8. 0 faces the viewer;
    /// π/2 is edge-on.
    ///
    /// `d cos a − r sin a = r d` is `R cos(a + φ) = r d`, with `R = √(d² + r²)` and
    /// `φ = atan2(r, d)`.
    static func coverAngle(showing r: Double) -> Double {
        let d = perspective
        let radius = (d * d + r * r).squareRoot()
        return acos(min(1, r * d / radius)) - atan2(r, d)
    }
}

/// Where one record stands on the shelf, and how its cover is turned.
public struct ShelfRecordPlacement: Equatable, Sendable {
    /// The side of the spine the cover is hinged on.
    public enum CoverSide: Equatable, Sendable {
        /// The cover shows to the left of its spine, as on records right of the middle.
        case left
        /// The cover shows to the right of its spine, as on records left of the middle.
        case right
    }

    /// The distance from the middle, in records; negative is to the left.
    public let offset: Double
    /// How much smaller than the middle record this one is drawn: 1 in the middle.
    public let scale: Double
    /// The spine's centre, in points from the middle of the shelf; negative is to the left.
    /// Every record is centred on the same horizontal line. In the middle the spine has no width
    /// and sits at the cover's edge, so `x` jumps from one edge to the other as a record crosses
    /// the middle; the record's edges, `coverInnerEdge` and `spineOuterEdge`, move smoothly.
    public let x: Double
    /// The record's height, and its cover's width, in points.
    public let size: Double
    /// The spine's width, in points: 0 in the middle, where the spine is turned away.
    public let spineWidth: Double
    /// The share of the cover's width that shows beside the spine: all of it (1) in the middle,
    /// least on the first record either side, then more outward.
    public let visibleCover: Double
    /// How far the cover is turned from facing the viewer, in radians, about its hinge at the
    /// spine's inner edge: 0 (facing) in the middle, most on the first record either side, then
    /// less outward.
    public let coverAngle: Double
    /// The side the cover is on: always toward the middle.
    public let coverSide: CoverSide
    /// Draw order: records nearer the middle are in front.
    public let zIndex: Double

    /// The x of the cover's visible edge nearest the middle, in points.
    public var coverInnerEdge: Double {
        let spineEdge = x + (coverSide == .left ? -1 : 1) * spineWidth / 2
        return spineEdge + (coverSide == .left ? -1 : 1) * visibleCover * size
    }

    /// The x of the spine's edge furthest from the middle, in points: the record's outer edge.
    /// The middle record counts as one on the right, so this is its right edge, and
    /// `coverInnerEdge` its left.
    public var spineOuterEdge: Double {
        x + (coverSide == .left ? 1 : -1) * spineWidth / 2
    }
}
