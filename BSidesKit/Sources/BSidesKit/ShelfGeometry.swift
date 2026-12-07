import Foundation

/// The shelf's geometry: where each record stands and how far its cover is turned
/// (docs/design.md → The shelf → Geometry, #12).
///
/// The middle record stands spine-on. Its neighbours turn their covers toward it, more the
/// further out they are, each cover hinged at its spine's inner edge; the row shrinks toward the
/// edges, and outer records pass behind inner ones. Lengths are in points, from the middle
/// record's height `h`; `k` is a record's distance from the middle, in records.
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
    /// The gap between the middle spine and the first cover, as a share of `h`.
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

    /// The record `offset` records from the middle: 0 is the middle, negative is to the left, and
    /// a fraction is a record mid-swipe. Every quantity is continuous in `offset`, so the shelf
    /// moves smoothly between snapped positions.
    public func record(at offset: Double) -> ShelfRecordPlacement {
        let k = abs(offset)
        let scale = scale(at: k)
        let size = recordHeight * scale
        let visibleCover = visibleCover(at: k)
        let side: ShelfRecordPlacement.CoverSide = offset < 0 ? .right : .left
        return ShelfRecordPlacement(
            offset: offset,
            scale: scale,
            x: (offset < 0 ? -1 : 1) * spineCentre(at: k),
            size: size,
            spineWidth: recordHeight * spineShare * scale,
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

    /// The spine's centre, from the middle spine's centre. The design spaces spine centres
    /// `0.22 h` apart, times the records' scale; integrating the scale over the distance gives
    /// `0.22 h · atan(√c k) / √c`. Each step is within 0.1 pt of the average scale of its pair,
    /// and the spines in the design's landscape frame (h = 200) are within 0.2 pt of it, twelve
    /// records out; unlike a sum of pairs, it has no kinks mid-swipe.
    func spineCentre(at k: Double) -> Double {
        let root = falloff.squareRoot()
        let distance = root > 0 ? atan(root * k) / root : k
        return Self.spacingShare * recordHeight * distance
    }

    /// The share of a cover's width that shows: what the spacing leaves the first record after
    /// its spine and the gap, a little more per record outward, at most 0.42.
    ///
    /// Between whole records it changes without a jolt in how fast the cover turns. From the
    /// middle to the first record it grows from nothing along a curve that arrives at the
    /// outward slope, and it eases into the cap over a quarter record either side. Whole
    /// positions keep the design's values.
    func visibleCover(at k: Double) -> Double {
        let first = Self.spacingShare - spineShare - Self.firstGapShare
        let step = Self.visibleCoverStep
        let cap = Self.maxVisibleCover
        if k < 1 {
            // r(0) = 0, r(1) = first, r'(1) = step.
            return (2 * first - step) * k + (step - first) * k * k
        }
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
    /// π/2 is edge-on, as in the middle record.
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
    /// The spine's centre, in points from the middle spine's centre; negative is to the left.
    /// Every record is centred on the same horizontal line.
    public let x: Double
    /// The record's height, and its cover's width, in points.
    public let size: Double
    /// The spine's width, in points.
    public let spineWidth: Double
    /// The share of the cover's width that shows beside the spine: 0 in the middle.
    public let visibleCover: Double
    /// How far the cover is turned from facing the viewer, in radians, about its hinge at the
    /// spine's inner edge: π/2 (edge-on) in the middle, less outward.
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

    /// The x of the spine's edge furthest from the middle, in points. The middle record counts
    /// as one on the right, so this is its right edge.
    public var spineOuterEdge: Double {
        x + (coverSide == .left ? 1 : -1) * spineWidth / 2
    }
}
