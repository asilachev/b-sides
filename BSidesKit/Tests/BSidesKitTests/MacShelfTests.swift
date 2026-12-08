import Foundation
import Testing
@testable import BSidesKit

/// The Mac's ways to roll the shelf (#22): the arrow keys, a mouse wheel, a trackpad, the
/// pointer's hover and clicks, and the search field.
@Suite("Mac shelf")
struct MacShelfTests {
    /// The Mac's record height (docs/design.md → The shelf: "the Mac (232 pt)").
    let mac = ShelfGeometry(recordHeight: 232)

    // MARK: Keys

    @Test("An arrow key rolls the shelf one record from the nearest whole record")
    func arrowRollsOneRecord() {
        #expect(ShelfStep.target(from: 4, pending: nil, by: 1, count: 10) == 5)
        #expect(ShelfStep.target(from: 4, pending: nil, by: -1, count: 10) == 3)
        // Mid-swipe it steps from the record nearest the middle.
        #expect(ShelfStep.target(from: 4.4, pending: nil, by: 1, count: 10) == 5)
        #expect(ShelfStep.target(from: 4.6, pending: nil, by: -1, count: 10) == 4)
    }

    @Test("A key pressed again mid-roll goes one past where the roll was heading")
    func repeatedArrowGoesFurther() {
        // Rolling from 4 to 5, the shelf is at 4.3 when the key comes again: on to 6, not 5.
        #expect(ShelfStep.target(from: 4.3, pending: 5, by: 1, count: 10) == 6)
        #expect(ShelfStep.target(from: 4.3, pending: 5, by: -1, count: 10) == 4)
    }

    @Test("The arrow keys stop at the ends of the shelf")
    func arrowStopsAtTheEnds() {
        #expect(ShelfStep.target(from: 0, pending: nil, by: -1, count: 10) == 0)
        #expect(ShelfStep.target(from: 9, pending: nil, by: 1, count: 10) == 9)
        #expect(ShelfStep.target(from: 0, pending: nil, by: 1, count: 0) == 0)
    }

    @Test("A wheel notch up brings an earlier album, down a later one")
    func wheelNotchDirection() {
        #expect(ShelfStep.notch(3) == -1)
        #expect(ShelfStep.notch(-0.5) == 1)
        #expect(ShelfStep.notch(0) == 0)
    }

    // MARK: Trackpad

    @Test("A trackpad scroll moves the shelf as a drag does")
    func trackpadFollowsLikeADrag() {
        let points = ShelfDrag.pointsPerRecord(mac)
        var wheel = ShelfWheel(from: 5)
        let position = wheel.scroll(by: -points, at: 0, pointsPerRecord: points, count: 20)
        // Fingers moving left bring the next album to the middle.
        #expect(abs(position - 6) < 1e-9)
        let drag = ShelfDrag.position(from: 5, translation: -points, pointsPerRecord: points, count: 20)
        #expect(position == drag)
    }

    @Test("A trackpad scroll past the end gives with resistance")
    func trackpadResistsPastTheEnd() {
        let points = ShelfDrag.pointsPerRecord(mac)
        var wheel = ShelfWheel(from: 0)
        let position = wheel.scroll(by: 3 * points, at: 0, pointsPerRecord: points, count: 20)
        #expect(position < 0)
        #expect(position > -1)
    }

    @Test("Fingers that lift while moving fling the shelf on, onto a whole record")
    func trackpadReleaseFlings() {
        let points = ShelfDrag.pointsPerRecord(mac)
        var wheel = ShelfWheel(from: 5)
        // 120 events a second, 20 pt each, to the left: 2,400 pt a second.
        for step in 0..<12 {
            _ = wheel.scroll(by: -20, at: Double(step) / 120, pointsPerRecord: points, count: 100)
        }
        #expect(abs(wheel.velocity(at: 11.0 / 120) + 2_400) < 400)
        let fling = wheel.release(at: 11.0 / 120, pointsPerRecord: points, count: 100)
        #expect(fling.target > fling.start + 1)
        #expect(fling.target == fling.target.rounded())
    }

    @Test("Fingers that rest before lifting settle on the nearest record")
    func trackpadRestThenReleaseSettles() {
        let points = ShelfDrag.pointsPerRecord(mac)
        var wheel = ShelfWheel(from: 5)
        _ = wheel.scroll(by: -0.4 * points, at: 0, pointsPerRecord: points, count: 100)
        #expect(wheel.velocity(at: 0.5) == 0)
        let fling = wheel.release(at: 0.5, pointsPerRecord: points, count: 100)
        #expect(fling.target == 5)
    }

    // MARK: Pointer

    @Test("The pointer anywhere on the facing cover finds the middle album")
    func pointerOnTheFacingCover() {
        let reach = mac.reach(inWidth: 852)
        #expect(mac.record(atX: 0, y: 0, position: 7, count: 20, reach: reach) == 7)
        #expect(mac.record(atX: 0, y: 100, position: 7, count: 20, reach: reach) == 7)
        // Its whole cover, edge to edge (#85).
        #expect(mac.record(atX: -115, y: -100, position: 7, count: 20, reach: reach) == 7)
        #expect(mac.record(atX: 115, y: 100, position: 7, count: 20, reach: reach) == 7)
        // Mid-roll, the cover turning in and the one turning away each find their album.
        let coming = mac.record(at: 0.5)
        let leaving = mac.record(at: -0.5)
        let comingMiddle = (coming.coverInnerEdge + coming.spineOuterEdge) / 2
        let leavingMiddle = (leaving.coverInnerEdge + leaving.spineOuterEdge) / 2
        #expect(mac.record(atX: comingMiddle, y: 0, position: 6.5, count: 20, reach: reach) == 7)
        #expect(mac.record(atX: leavingMiddle, y: 0, position: 6.5, count: 20, reach: reach) == 6)
    }

    @Test("The pointer on a record's spine or the cover that shows finds that record")
    func pointerOnNeighbours() {
        let reach = mac.reach(inWidth: 852)
        for k in [-4, -2, -1, 1, 3, 6] {
            let placement = mac.record(at: Double(k))
            #expect(mac.record(atX: placement.x, y: 0, position: 10, count: 30, reach: reach) == 10 + k)
            // Halfway across the visible part of its cover.
            let cover = (placement.coverInnerEdge + placement.x) / 2
            #expect(mac.record(atX: cover, y: 0, position: 10, count: 30, reach: reach) == 10 + k)
        }
    }

    @Test("The pointer finds the right record mid-roll")
    func pointerMidRoll() {
        let reach = mac.reach(inWidth: 852)
        let placement = mac.record(at: 2 - 0.5)
        #expect(mac.record(atX: placement.x, y: 0, position: 8.5, count: 30, reach: reach) == 10)
    }

    @Test("Above and below the records, and past the last one, the pointer finds nothing")
    func pointerOffTheRecords() {
        let reach = mac.reach(inWidth: 852)
        #expect(mac.record(atX: 0, y: 117, position: 3, count: 20, reach: reach) == nil)
        #expect(mac.record(atX: 0, y: -140, position: 3, count: 20, reach: reach) == nil)
        // The last album is in the middle: nothing to its right but the floor.
        let beyond = mac.record(at: 3).x
        #expect(mac.record(atX: beyond, y: 0, position: 19, count: 20, reach: reach) == nil)
        #expect(mac.record(atX: 0, y: 0, position: 0, count: 0, reach: reach) == nil)
    }

    @Test("Outer records are smaller: the pointer above one finds nothing where the middle would")
    func pointerRespectsScale() {
        let reach = mac.reach(inWidth: 852)
        let far = mac.record(at: 6)
        let y = (far.size / 2 + mac.recordHeight / 2) / 2
        #expect(mac.record(atX: far.x, y: y, position: 10, count: 30, reach: reach) == nil)
    }

    // MARK: Search

    let albums: [(artist: String, title: String)] = [
        (artist: "Ada Vale", title: "Northern Glass"),
        (artist: "Bright Orchard", title: "Vale of Tides"),
        (artist: "Corvo Lune", title: "Ásgeir Sky"),
        (artist: "Dune Atlas", title: "Night Vale"),
    ]

    @Test("Search finds an artist that starts with the query first")
    func searchPrefersArtistPrefix() {
        #expect(ShelfSearch.bestMatch("vale", in: albums) == 1)
        #expect(ShelfSearch.bestMatch("Ada", in: albums) == 0)
    }

    @Test("Search ranks title prefixes, then words, then anything inside")
    func searchRanks() {
        #expect(ShelfSearch.bestMatch("night", in: albums) == 3)
        #expect(ShelfSearch.bestMatch("tides", in: albums) == 1)
        #expect(ShelfSearch.bestMatch("tlas", in: albums) == 3)
    }

    @Test("Search ignores case and accents")
    func searchFolds() {
        #expect(ShelfSearch.bestMatch("ASGEIR", in: albums) == 2)
        #expect(ShelfSearch.bestMatch("ásgeir", in: albums) == 2)
    }

    @Test("A blank or unmatched query finds nothing")
    func searchNothing() {
        #expect(ShelfSearch.bestMatch("  ", in: albums) == nil)
        #expect(ShelfSearch.bestMatch("zebra", in: albums) == nil)
    }
}
