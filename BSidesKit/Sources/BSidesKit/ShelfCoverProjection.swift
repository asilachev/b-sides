import Foundation

/// The 2D projective transform that turns a record's cover about its hinge, in perspective
/// (docs/design.md → The shelf → Geometry: "Perspective distance", "Cover angle").
///
/// The cover is a square `size` points wide, in its own coordinates (origin top left, y down).
/// It turns about the vertical line through its hinge, the edge it shares with the spine; the
/// eye looks at the hinge from `ShelfGeometry.perspective × size` away, level with the cover's
/// middle, as in the design file. Seen that way, a cover turned by `coverAngle` shows
/// `visibleCover` of its width, so the drawing and the geometry agree.
///
/// The matrix multiplies row vectors `[x y 1]`, as SwiftUI's `ProjectionTransform` and Core
/// Animation do.
public struct ShelfCoverProjection: Equatable, Sendable {
    public let m11, m12, m13: Double
    public let m21, m22, m23: Double
    public let m31, m32, m33: Double

    /// - Parameters:
    ///   - angle: how far the cover is turned from facing the viewer, in radians (`coverAngle`).
    ///   - size: the cover's side, in points.
    ///   - side: where the cover shows from its spine. A cover on the left is hinged on its right
    ///     edge, and its free edge swings away to the right; the mirror image on the right.
    public init(angle: Double, size: Double, side: ShelfRecordPlacement.CoverSide) {
        let distance = ShelfGeometry.perspective * size
        // The hinge, and the rotation's direction, so the free edge always moves away.
        let hingeX = side == .left ? size : 0
        let theta = side == .left ? -angle : angle
        let centreY = size / 2
        let s = distance > 0 ? sin(theta) / distance : 0
        let c = cos(theta)
        // Rotating about the hinge and dividing by depth, written out:
        //   w  = 1 + (x − hx) · sin θ / D
        //   x' = hx + (x − hx) cos θ / w,   y' = cy + (y − cy) / w
        m11 = hingeX * s + c
        m12 = centreY * s
        m13 = s
        m21 = 0
        m22 = 1
        m23 = 0
        m31 = hingeX * (1 - hingeX * s) - hingeX * c
        m32 = -centreY * hingeX * s
        m33 = 1 - hingeX * s
    }

    /// Where a point of the flat cover lands once turned.
    public func apply(x: Double, y: Double) -> (x: Double, y: Double) {
        let px = x * m11 + y * m21 + m31
        let py = x * m12 + y * m22 + m32
        let w = x * m13 + y * m23 + m33
        return (px / w, py / w)
    }
}
