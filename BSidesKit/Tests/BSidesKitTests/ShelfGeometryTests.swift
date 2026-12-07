import Foundation
import Testing
@testable import BSidesKit

/// docs/design.md → The shelf → Geometry (#12). iPhone portrait: the middle record is 270 pt.
@Suite("Shelf geometry")
struct ShelfGeometryTests {
    let h = 270.0
    var shelf: ShelfGeometry { ShelfGeometry(recordHeight: h) }

    @Test("The middle record stands spine-on")
    func middleStandsSpineOn() {
        let middle = shelf.record(at: 0)
        #expect(middle.x == 0)
        #expect(middle.scale == 1)
        #expect(middle.size == h)
        #expect(middle.spineWidth == 0.05 * h)
        #expect(middle.visibleCover == 0)
        #expect(abs(middle.coverAngle - .pi / 2) < 1e-12)
        #expect(middle.zIndex == 0)
    }

    @Test("Covers turn toward the middle, more the further out")
    func coversTurnTowardTheMiddle() {
        for k in 1...12 {
            let right = shelf.record(at: Double(k))
            let left = shelf.record(at: -Double(k))
            #expect(right.coverSide == .left)
            #expect(left.coverSide == .right)
            #expect(right.coverInnerEdge < right.x)
            #expect(left.coverInnerEdge > left.x)
        }
        // Further out, more of the cover shows and it faces the viewer more, up to 0.42 of it.
        let angles = (1...9).map { shelf.record(at: Double($0)).coverAngle }
        #expect(zip(angles, angles.dropFirst()).allSatisfy { $0 > $1 })
        #expect(shelf.record(at: 12).visibleCover == 0.42)
        #expect(shelf.record(at: 20).visibleCover == 0.42)
    }

    @Test("The first cover shows what the spacing leaves after the spine and the gap")
    func firstCoverShowsWhatTheSpacingLeaves() {
        #expect(abs(shelf.record(at: 1).visibleCover - 0.13) < 1e-12)
        #expect(abs(shelf.record(at: 2).visibleCover - 0.165) < 1e-12)
        let preview = ShelfGeometry(recordHeight: h, spineShare: ShelfGeometry.previewSpineShare)
        #expect(abs(preview.record(at: 1).visibleCover - 0.12) < 1e-12)
    }

    @Test("The first cover starts 0.04 h from the middle spine")
    func firstCoverStartsAGapFromTheMiddleSpine() {
        let middle = shelf.record(at: 0)
        let first = shelf.record(at: 1)
        let gap = first.coverInnerEdge - middle.spineOuterEdge
        #expect(abs(gap - 0.04 * h) < 0.001 * h)
    }

    @Test("Records shrink outward")
    func recordsShrinkOutward() {
        let scales = (0...30).map { shelf.record(at: Double($0)).scale }
        #expect(zip(scales, scales.dropFirst()).allSatisfy { $0 > $1 })
        #expect(abs(shelf.record(at: 1).scale - 1 / 1.0045) < 1e-12)
        #expect(abs(shelf.record(at: 5).scale - 1 / 1.1125) < 1e-12)
        #expect(shelf.record(at: 3).size == h * shelf.record(at: 3).scale)
        #expect(shelf.record(at: 3).spineWidth == 0.05 * h * shelf.record(at: 3).scale)
        let wide = ShelfGeometry(recordHeight: h, falloff: ShelfGeometry.wideFalloff)
        #expect(wide.record(at: 5).scale > shelf.record(at: 5).scale)
    }

    @Test("Spine centres are 0.22 h apart, times the average scale of the two records")
    func spineCentresAreSpacedByScale() {
        for k in 1...15 {
            let inner = shelf.record(at: Double(k - 1))
            let outer = shelf.record(at: Double(k))
            let expected = 0.22 * h * (inner.scale + outer.scale) / 2
            #expect(abs((outer.x - inner.x) - expected) < 0.1, "between records \(k - 1) and \(k)")
        }
    }

    @Test("Outer covers pass behind inner spines")
    func outerCoversPassBehindInnerSpines() {
        // The first two covers fit between the spines; from the third on, each reaches behind
        // the spine of the record inside it, and is drawn behind it.
        for k in 1...2 {
            #expect(shelf.record(at: Double(k)).coverInnerEdge > shelf.record(at: Double(k - 1)).spineOuterEdge)
        }
        for k in 3...12 {
            let inner = shelf.record(at: Double(k - 1))
            let outer = shelf.record(at: Double(k))
            #expect(outer.coverInnerEdge < inner.spineOuterEdge, "record \(k)")
            #expect(outer.zIndex < inner.zIndex, "record \(k)")
        }
    }

    @Test("The cover angle shows the visible share in perspective")
    func coverAngleSolvesThePerspective() {
        let d = ShelfGeometry.perspective
        for k in stride(from: 0.25, through: 12, by: 0.25) {
            let record = shelf.record(at: k)
            let a = record.coverAngle
            #expect(abs(d * cos(a) / (d + sin(a)) - record.visibleCover) < 1e-12, "at \(k)")
        }
        #expect(abs(ShelfGeometry.coverAngle(showing: 1)) < 1e-12)
    }

    @Test("It matches the landscape shelf in the design file")
    func matchesTheDesignsLandscapeShelf() {
        // Measured on 2026-12-07 from frame `03 Shelf · landscape` (h = 200): spine centres and
        // heights in points, and each cover's tilt in degrees.
        let landscape = ShelfGeometry(recordHeight: 200)
        let measured: [(k: Int, x: Double, height: Double, tilt: Double)] = [
            (1, 43.901, 199.104, 78.42), (2, 87.414, 196.464, 75.31), (3, 130.169, 192.215, 72.19),
            (6, 250.840, 172.117, 62.88), (9, 356.109, 146.574, 53.60), (12, 444.414, 121.359, 52.72),
        ]
        for m in measured {
            let record = landscape.record(at: Double(m.k))
            #expect(abs(record.x - m.x) < 0.2, "x of record \(m.k)")
            #expect(abs(record.size - m.height) < 0.01, "height of record \(m.k)")
            #expect(abs(record.coverAngle * 180 / .pi - m.tilt) < 0.01, "tilt of record \(m.k)")
        }
        #expect(abs(landscape.record(at: 0).spineWidth - 10) < 1e-9)
    }

    @Test("A record left of the middle mirrors its twin on the right")
    func leftMirrorsRight() {
        for k in stride(from: 0.5, through: 10, by: 0.5) {
            let right = shelf.record(at: k)
            let left = shelf.record(at: -k)
            #expect(left.x == -right.x)
            #expect(left.scale == right.scale)
            #expect(left.coverAngle == right.coverAngle)
            #expect(left.coverInnerEdge == -right.coverInnerEdge)
        }
    }

    @Test("Mid-swipe, covers turn without a jolt")
    func coversTurnWithoutAJolt() {
        // How fast a cover turns is the same just before and just after the first record and
        // either end of the ease into the cap, where the visible share changes its formula.
        let capStart = 1 + (0.42 - 0.13) / 0.035
        let delta = 1e-5
        func turnRate(_ a: Double, _ b: Double) -> Double {
            (shelf.record(at: b).coverAngle - shelf.record(at: a).coverAngle) / (b - a)
        }
        for k in [0.5, 1, 2.5, capStart - 0.25, capStart, capStart + 0.25] {
            let before = turnRate(k - delta, k)
            let after = turnRate(k, k + delta)
            #expect(abs(after - before) < 1e-3, "at \(k)")
        }
        // Whole positions keep the design's values.
        #expect(abs(shelf.record(at: 9).visibleCover - 0.41) < 1e-12)
        #expect(shelf.record(at: 10).visibleCover == 0.42)
    }

    @Test("Mid-swipe, every record moves smoothly between snapped positions")
    func midSwipeInterpolatesSmoothly() {
        // No jumps: a tiny change in the offset, at and between whole records and through the
        // middle, makes a tiny change in every quantity.
        let epsilon = 1e-7
        for k in stride(from: -10.0, through: 10, by: 0.25) {
            let before = shelf.record(at: k - epsilon)
            let after = shelf.record(at: k + epsilon)
            #expect(abs(after.x - before.x) < 1e-4, "x at \(k)")
            #expect(abs(after.scale - before.scale) < 1e-6, "scale at \(k)")
            #expect(abs(after.spineWidth - before.spineWidth) < 1e-4, "spine at \(k)")
            #expect(abs(after.coverAngle - before.coverAngle) < 1e-4, "angle at \(k)")
        }
        // The row only ever moves one way as the offset grows, and slows outward.
        let xs = stride(from: -12.0, through: 12, by: 0.01).map { shelf.record(at: $0).x }
        #expect(zip(xs, xs.dropFirst()).allSatisfy { $0 < $1 })
        let steps = (0...12).map { shelf.record(at: Double($0) + 1).x - shelf.record(at: Double($0)).x }
        #expect(zip(steps, steps.dropFirst()).allSatisfy { $0 > $1 })
    }
}
