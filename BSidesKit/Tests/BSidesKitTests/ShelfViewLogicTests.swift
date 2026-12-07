import Foundation
import Testing
import BSidesDemo
@testable import BSidesKit

/// The logic under the shelf view (#13): which records to build, how covers are drawn turned,
/// and how the shelf rolls.
@Suite("Shelf window")
struct ShelfWindowTests {
    let portrait = ShelfGeometry(recordHeight: 270)

    @Test("Only the records that show in the window are built")
    func onlyVisibleRecordsAreBuilt() {
        // The iPhone's portrait window is 402 pt wide.
        let reach = portrait.reach(inWidth: 402)
        let last = portrait.record(at: reach - 1)
        let beyond = portrait.record(at: reach)
        #expect(abs(last.coverInnerEdge) < 201)
        #expect(abs(beyond.coverInnerEdge) >= 201)
        let indices = ShelfWindow.indices(around: 500, reach: reach, count: 1_000)
        #expect(indices.count < 20)
        #expect(indices.contains(500))
    }

    @Test("A wider window builds more records, never the whole library")
    func widerWindowBuildsMore() {
        let landscape = ShelfGeometry(recordHeight: 200)
        let narrow = landscape.reach(inWidth: 402)
        let wide = landscape.reach(inWidth: 874)
        #expect(wide > narrow)
        #expect(ShelfWindow.indices(around: 500, reach: wide, count: 1_000).count < 60)
    }

    @Test("Mid-swipe the window covers the records either side")
    func windowCoversFractionalPositions() {
        let indices = ShelfWindow.indices(around: 10.5, reach: 3, count: 100)
        #expect(indices == 8..<14)
    }

    @Test("The window stays inside the library")
    func windowClampsToTheLibrary() {
        #expect(ShelfWindow.indices(around: 0, reach: 5, count: 3) == 0..<3)
        #expect(ShelfWindow.indices(around: -0.4, reach: 2, count: 10) == 0..<2)
        #expect(ShelfWindow.indices(around: 9, reach: 2, count: 10) == 7..<10)
        #expect(ShelfWindow.indices(around: 3, reach: 5, count: 0).isEmpty)
    }
}

@Suite("Shelf cover projection")
struct ShelfCoverProjectionTests {
    let h = 270.0

    @Test("A turned cover shows its visible share of its width")
    func turnedCoverShowsItsVisibleShare() {
        let shelf = ShelfGeometry(recordHeight: h)
        for k in [0.5, 1, 2, 4.3, 9, 15] {
            for record in [shelf.record(at: k), shelf.record(at: -k)] {
                let size = record.size
                let projection = ShelfCoverProjection(
                    angle: record.coverAngle, size: size, side: record.coverSide)
                let hingeX = record.coverSide == .left ? size : 0
                let freeX = size - hingeX
                let hinge = projection.apply(x: hingeX, y: size / 2)
                let free = projection.apply(x: freeX, y: size / 2)
                #expect(abs(hinge.x - hingeX) < 1e-9)
                #expect(abs(abs(free.x - hinge.x) - record.visibleCover * size) < 1e-9)
            }
        }
    }

    @Test("The free edge moves away from the viewer, so it looks shorter")
    func freeEdgeRecedes() {
        let projection = ShelfCoverProjection(angle: 1.2, size: h, side: .left)
        let top = projection.apply(x: 0, y: 0)
        let bottom = projection.apply(x: 0, y: h)
        #expect(bottom.y - top.y < h)
        #expect(abs((top.y + bottom.y) / 2 - h / 2) < 1e-9)
        // The hinge keeps its full height.
        #expect(abs(projection.apply(x: h, y: 0).y) < 1e-9)
    }

    @Test("A cover facing the viewer is left as it is")
    func flatCoverIsUnchanged() {
        let projection = ShelfCoverProjection(angle: 0, size: h, side: .right)
        let point = projection.apply(x: 37, y: 211)
        #expect(abs(point.x - 37) < 1e-9)
        #expect(abs(point.y - 211) < 1e-9)
    }

    @Test("Covers on either side mirror each other")
    func sidesMirror() {
        let left = ShelfCoverProjection(angle: 0.9, size: h, side: .left)
        let right = ShelfCoverProjection(angle: 0.9, size: h, side: .right)
        for (x, y) in [(0.0, 0.0), (40, 100), (200, 270)] {
            let a = left.apply(x: x, y: y)
            let b = right.apply(x: h - x, y: y)
            #expect(abs(a.x - (h - b.x)) < 1e-9)
            #expect(abs(a.y - b.y) < 1e-9)
        }
    }
}

@Suite("Shelf motion")
struct ShelfMotionTests {
    @Test("Dragging left brings later albums to the middle, with the finger")
    func dragFollowsTheFinger() {
        let geometry = ShelfGeometry(recordHeight: 270)
        let step = ShelfDrag.pointsPerRecord(geometry)
        #expect(abs(step - geometry.record(at: 1).x) < 1e-12)
        let moved = ShelfDrag.position(from: 10, translation: -2.5 * step, pointsPerRecord: step, count: 100)
        #expect(abs(moved - 12.5) < 1e-9)
    }

    @Test("Past either end the shelf gives with resistance")
    func overscrollResists() {
        #expect(ShelfDrag.rubberBand(4, count: 10) == 4)
        let before = ShelfDrag.rubberBand(-1, count: 10)
        let after = ShelfDrag.rubberBand(10, count: 10)
        #expect(before < 0 && before > -0.5)
        #expect(after > 9 && after < 9.5)
        #expect(ShelfDrag.rubberBand(-1_000, count: 10) > -2)
    }

    @Test("Every release comes to rest on a whole record")
    func releaseSnapsToAWholeRecord() {
        for start in [0.0, 3.2, 3.5, 3.8, 41.49, -0.6, 99.7] {
            for velocity in [-40.0, -3, -0.2, 0, 0.2, 3, 40] {
                let fling = ShelfFling(from: start, velocity: velocity, count: 100)
                #expect(fling.target == fling.target.rounded())
                #expect((0...99).contains(fling.target))
                #expect(fling.position(at: fling.duration) == fling.target)
                #expect(abs(fling.position(at: fling.duration - 1e-6) - fling.target) < 0.002)
                #expect(fling.duration < 3)
            }
        }
    }

    @Test("A release starts at the finger's position and speed")
    func releaseIsContinuous() {
        // Speeds whose glide needs neither the shortest nor the longest time.
        for (start, velocity) in [(3.3, 12.0), (3.3, -12), (40, 30), (7.6, 0.4), (7.6, -0.4), (5, 0)] {
            let fling = ShelfFling(from: start, velocity: velocity, count: 100)
            #expect(abs(fling.position(at: 0) - start) < 1e-12)
            #expect(abs(fling.velocity(at: 0) - velocity) < 1e-9)
        }
    }

    @Test("A fast swipe glides further than a slow one, and never back past its stop")
    func fastSwipeGlides() {
        let slow = ShelfFling(from: 10, velocity: 4, count: 1_000)
        let fast = ShelfFling(from: 10, velocity: 40, count: 1_000)
        #expect(fast.target > slow.target)
        #expect(fast.target >= 20)
        var previous = fast.position(at: 0)
        for step in 1...200 {
            let now = fast.position(at: Double(step) / 120)
            #expect(now >= previous)
            #expect(now <= fast.target)
            previous = now
        }
    }

    @Test("A slow release settles on the nearest record")
    func slowReleaseSettlesOnTheNearest() {
        #expect(ShelfFling(from: 3.4, velocity: 0, count: 10).target == 3)
        #expect(ShelfFling(from: 3.6, velocity: 0, count: 10).target == 4)
        #expect(ShelfFling(from: 3.6, velocity: -0.5, count: 10).target == 4)
    }

    @Test("A fling stops at the ends of the shelf")
    func flingStopsAtTheEnds() {
        #expect(ShelfFling(from: 2, velocity: -80, count: 10).target == 0)
        #expect(ShelfFling(from: 8, velocity: 80, count: 10).target == 9)
        #expect(ShelfFling(from: -0.4, velocity: -5, count: 10).target == 0)
        #expect(ShelfFling(from: 9.3, velocity: 5, count: 10).target == 9)
    }
}

@Suite("Shelf order")
struct ShelfOrderTests {
    @Test("A–Z by artist, then each artist's albums by year, undated last")
    func alphabeticalByArtistThenYear() {
        let albums = ShelfOrder.byArtist(DemoPlexLibrary().allAlbums)
        #expect(albums.count == 120)
        for (a, b) in zip(albums, albums.dropFirst()) {
            let artist = (a.parentTitle ?? "").localizedStandardCompare(b.parentTitle ?? "")
            #expect(artist != .orderedDescending)
            if artist == .orderedSame {
                #expect((a.year ?? .max) <= (b.year ?? .max))
            }
        }
        // Each artist's albums stand together.
        let artists = albums.compactMap(\.parentTitle).map { $0.lowercased() }
        let runs = zip(artists, artists.dropFirst()).filter { $0 != $1 }.count + 1
        #expect(runs == Set(artists).count)
    }
}
