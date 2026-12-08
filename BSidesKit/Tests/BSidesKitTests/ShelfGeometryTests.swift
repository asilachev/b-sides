import Foundation
import Testing
@testable import BSidesKit

/// docs/design.md → The shelf → Geometry (#12). iPhone portrait: the middle record is 270 pt.
@Suite("Shelf geometry")
struct ShelfGeometryTests {
    let h = 270.0
    var shelf: ShelfGeometry { ShelfGeometry(recordHeight: h) }

    @Test("The middle record faces the viewer, its whole cover showing")
    func middleFacesTheViewer() {
        let middle = shelf.record(at: 0)
        #expect(middle.scale == 1)
        #expect(middle.size == h)
        #expect(middle.visibleCover == 1)
        #expect(abs(middle.coverAngle) < 1e-12)
        #expect(middle.zIndex == 0)
        // Its spine is turned away; the cover is centred, a whole record wide.
        #expect(middle.spineWidth == 0)
        #expect(abs(middle.coverInnerEdge + h / 2) < 1e-9)
        #expect(abs(middle.spineOuterEdge - h / 2) < 1e-9)
    }

    @Test("No record overlaps the facing cover at rest")
    func nothingOverlapsTheFacingCover() {
        for k in 1...30 {
            for record in [shelf.record(at: Double(k)), shelf.record(at: -Double(k))] {
                #expect(abs(record.coverInnerEdge) > h / 2, "record \(k)")
                #expect(abs(record.spineOuterEdge) > h / 2, "record \(k)")
            }
        }
    }

    @Test("Rolling, the middle record turns away as the next turns in, a gap apart")
    func middleTurnsAwayAsTheNextTurnsIn() {
        // The shelf rolls one record to the left: the middle record goes to -t, the next one
        // comes in from 1 - t.
        var previous: (out: Double, in: Double)?
        for step in 0...200 {
            let t = Double(step) / 200
            let leaving = shelf.record(at: -t)
            let coming = shelf.record(at: 1 - t)
            // It turns all the way; the last hundredth of a record, where it meets the first
            // record's outward slope, it is already as turned as the first record, within 0.001.
            if let previous, t <= 0.98 {
                #expect(leaving.visibleCover < previous.out, "leaving at \(t)")
            }
            if let previous, t >= 0.02 {
                #expect(coming.visibleCover > previous.in, "coming at \(t)")
            }
            #expect(leaving.visibleCover > 0.129, "leaving at \(t)")
            previous = (leaving.visibleCover, coming.visibleCover)
            // The cover turning away never overlaps the one turning in.
            let gap = coming.coverInnerEdge - leaving.coverInnerEdge
            #expect(gap >= 0.04 * h, "gap at \(t)")
        }
        // Halfway, they're turned alike.
        let left = shelf.record(at: -0.5)
        let right = shelf.record(at: 0.5)
        #expect(abs(left.coverAngle - right.coverAngle) < 1e-12)
        #expect(left.visibleCover > 0.13 && left.visibleCover < 1)
    }

    @Test("The facing cover and its first neighbours fit the width")
    func recordHeightFitsTheWidth() {
        // The iPhone in portrait (402 pt), the Mac's main area at its narrowest with the
        // inspector open (about 360 pt) and in landscape (874 pt) keep their heights.
        #expect(ShelfGeometry.recordHeight(preferred: 270, fittingWidth: 402) == 270)
        #expect(ShelfGeometry.recordHeight(preferred: 232, fittingWidth: 360) == 232)
        #expect(ShelfGeometry.recordHeight(preferred: 200, fittingWidth: 874) == 200)
        // A narrow window shrinks the shelf until they fit.
        let narrow = ShelfGeometry.recordHeight(preferred: 270, fittingWidth: 300)
        #expect(narrow < 270)
        let fitted = ShelfGeometry(recordHeight: narrow)
        #expect(abs(2 * fitted.record(at: 1).spineOuterEdge - 300) < 1e-9)
        #expect(ShelfGeometry.recordHeight(preferred: 270, fittingWidth: 0) == 0)
    }

    // MARK: Growing with the window (#95)

    /// The Mac's shelf at `width` with `height` to grow into.
    private func mac(_ width: Double, _ height: Double, falloff: Double = ShelfGeometry.standardFalloff) -> Double {
        ShelfGeometry.macRecordHeight(fittingWidth: width, height: height, falloff: falloff)
    }

    @Test("The Mac's shelf grows with the window's height")
    func macShelfGrowsWithTheHeight() {
        // A wide main area, the inspector hidden: the height decides, up to the most.
        let wide = ShelfGeometry.wideFalloff
        #expect(mac(1_128, 300, falloff: wide) == 300 / ShelfGeometry.portraitShelfShare)
        #expect(mac(1_128, 400, falloff: wide) > mac(1_128, 300, falloff: wide))
        #expect(mac(1_400, 2_000, falloff: wide) == 420)
        // Never taller than the height allows, so nothing below the shelf is pushed out.
        for height in stride(from: 0.0, through: 1_000, by: 50) {
            for width in [400.0, 788, 1_128, 1_600] {
                #expect(mac(width, height) * ShelfGeometry.portraitShelfShare <= height + 1e-9)
            }
        }
    }

    @Test("The Mac's shelf keeps four records either side while it grows")
    func macShelfKeepsItsNeighbours() {
        // The default window (1360 × 860) with the sidebar and the inspector open: the main area
        // is about 788 pt wide, and the shelf grows from 232 pt to show four records either side.
        let h = mac(788, 1_000)
        #expect(h > 232 && h < 300)
        let shelf = ShelfGeometry(recordHeight: h)
        #expect(abs(2 * shelf.record(at: 4).spineOuterEdge - 788) < 1e-9)
    }

    @Test("Showing neighbours never shrinks the Mac's shelf below the frame's 232 pt")
    func macShelfKeepsTheFramesHeight() {
        // 500 pt shows fewer than four records either side at 232 pt, but 232 pt it stays.
        #expect(mac(500, 1_000) == 232)
        // Only the facing cover and its first neighbours, or the height, make it smaller.
        #expect(mac(300, 1_000) == ShelfGeometry.recordHeight(preferred: 232, fittingWidth: 300))
        #expect(mac(500, 200) == 200 / ShelfGeometry.portraitShelfShare)
        #expect(mac(0, 1_000) == 0)
        #expect(mac(500, 0) == 0)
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
        // The first record is turned the most; further out, more of the cover shows and it faces
        // the viewer more, up to 0.42 of it.
        #expect(shelf.record(at: 0).coverAngle < shelf.record(at: 1).coverAngle)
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

    @Test("The first cover starts 0.04 h from the facing cover")
    func firstCoverStartsAGapFromTheFacingCover() {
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
        // From the first record out; the middle one has no spine showing.
        for k in 2...15 {
            let inner = shelf.record(at: Double(k - 1))
            let outer = shelf.record(at: Double(k))
            let expected = 0.22 * h * (inner.scale + outer.scale) / 2
            #expect(abs((outer.x - inner.x) - expected) < 0.1, "between records \(k - 1) and \(k)")
        }
    }

    @Test("Outer covers pass behind inner spines")
    func outerCoversPassBehindInnerSpines() {
        // The first two covers fit between the records; from the third on, each reaches behind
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
        // heights in points, and each cover's tilt in degrees. That frame has a spine-on record
        // in the middle; the facing cover moves the rest out by half a cover less half a spine
        // (#85), 95 pt, and leaves them as they were.
        let landscape = ShelfGeometry(recordHeight: 200)
        let room = (200 - 10) / 2.0
        let measured: [(k: Int, x: Double, height: Double, tilt: Double)] = [
            (1, 43.901, 199.104, 78.42), (2, 87.414, 196.464, 75.31), (3, 130.169, 192.215, 72.19),
            (6, 250.840, 172.117, 62.88), (9, 356.109, 146.574, 53.60), (12, 444.414, 121.359, 52.72),
        ]
        for m in measured {
            let record = landscape.record(at: Double(m.k))
            #expect(abs(record.x - room - m.x) < 0.2, "x of record \(m.k)")
            #expect(abs(record.size - m.height) < 0.01, "height of record \(m.k)")
            #expect(abs(record.coverAngle * 180 / .pi - m.tilt) < 0.01, "tilt of record \(m.k)")
        }
        #expect(abs(landscape.record(at: 1).spineWidth - 10 * landscape.record(at: 1).scale) < 1e-9)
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
        // The angle signed by the side the cover turns to: a cover crossing the middle turns on
        // through facing the viewer, as a card on a turntable does.
        func signedAngle(_ k: Double) -> Double {
            let record = shelf.record(at: k)
            return record.coverSide == .left ? record.coverAngle : -record.coverAngle
        }
        func turnRate(_ a: Double, _ b: Double) -> Double {
            (signedAngle(b) - signedAngle(a)) / (b - a)
        }
        for k in [-1, -0.5, 0, 0.25, 0.5, 0.75, 1, 2.5, capStart - 0.25, capStart, capStart + 0.25] {
            let before = turnRate(k - delta, k)
            let after = turnRate(k, k + delta)
            #expect(abs(after - before) < 1e-3, "at \(k)")
        }
        // The middle record starts turning from rest.
        #expect(abs(turnRate(0, delta)) < 1e-3)
        // A record's edges move without a jolt either: through the middle, where its spine
        // swaps sides, and at the first record, where the edge changes its formula.
        func edges(_ k: Double) -> (low: Double, high: Double) {
            let record = shelf.record(at: k)
            let a = record.coverInnerEdge
            let b = record.spineOuterEdge
            return (min(a, b), max(a, b))
        }
        for k in [-1.0, 0, 1] {
            let lowBefore = (edges(k).low - edges(k - delta).low) / delta
            let lowAfter = (edges(k + delta).low - edges(k).low) / delta
            #expect(abs(lowAfter - lowBefore) < 1e-2 * h, "left edge at \(k)")
            let highBefore = (edges(k).high - edges(k - delta).high) / delta
            let highAfter = (edges(k + delta).high - edges(k).high) / delta
            #expect(abs(highAfter - highBefore) < 1e-2 * h, "right edge at \(k)")
        }
        // Whole positions keep the design's values.
        #expect(abs(shelf.record(at: 9).visibleCover - 0.41) < 1e-12)
        #expect(shelf.record(at: 10).visibleCover == 0.42)
    }

    @Test("Mid-swipe, every record moves smoothly between snapped positions")
    func midSwipeInterpolatesSmoothly() {
        // No jumps: a tiny change in the offset, at and between whole records and through the
        // middle, makes a tiny change in every quantity. The spine's centre swaps from one edge
        // of the middle cover to the other, where the spine has no width: the record's edges
        // stay put.
        let epsilon = 1e-7
        for k in stride(from: -10.0, through: 10, by: 0.25) {
            let before = shelf.record(at: k - epsilon)
            let after = shelf.record(at: k + epsilon)
            if k != 0 {
                #expect(abs(after.x - before.x) < 1e-4, "x at \(k)")
            }
            let lowBefore = min(before.coverInnerEdge, before.spineOuterEdge)
            let lowAfter = min(after.coverInnerEdge, after.spineOuterEdge)
            let highBefore = max(before.coverInnerEdge, before.spineOuterEdge)
            let highAfter = max(after.coverInnerEdge, after.spineOuterEdge)
            #expect(abs(lowAfter - lowBefore) < 1e-4, "left edge at \(k)")
            #expect(abs(highAfter - highBefore) < 1e-4, "right edge at \(k)")
            #expect(abs(after.visibleCover - before.visibleCover) < 1e-6, "cover at \(k)")
            #expect(abs(after.scale - before.scale) < 1e-6, "scale at \(k)")
            #expect(abs(after.spineWidth - before.spineWidth) < 1e-4, "spine at \(k)")
            #expect(abs(after.coverAngle - before.coverAngle) < 1e-4, "angle at \(k)")
        }
        // The row only ever moves one way as the offset grows, and slows outward.
        let xs = stride(from: -12.0, through: 12, by: 0.01).map { shelf.record(at: $0).x }
        #expect(zip(xs, xs.dropFirst()).allSatisfy { $0 < $1 })
        let steps = (1...12).map { shelf.record(at: Double($0) + 1).x - shelf.record(at: Double($0)).x }
        #expect(zip(steps, steps.dropFirst()).allSatisfy { $0 > $1 })
    }
}
