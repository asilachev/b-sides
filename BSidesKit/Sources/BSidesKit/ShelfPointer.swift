import Foundation

// The shelf under a keyboard, a pointer and a scroll wheel: the Mac's ways to roll it
// (docs/design.md → The shelf → On the Mac, #22). Positions are in records, as in `ShelfDrag`.

/// The arrow keys and a mouse wheel's notches: one record at a time.
public enum ShelfStep {
    /// Where the shelf rolls to for `step` records from where it is now.
    ///
    /// - Parameters:
    ///   - position: where the shelf is now, possibly mid-roll.
    ///   - pending: the whole record a roll under way is heading for, if any, so a key pressed
    ///     again before it lands goes one further rather than back to the nearest record.
    ///   - step: records to move; negative is toward the start.
    ///   - count: how many albums the shelf has.
    public static func target(from position: Double, pending: Double?, by step: Int, count: Int) -> Double {
        let last = Double(max(count - 1, 0))
        let base = pending ?? position.rounded()
        return min(max(base + Double(step), 0), last)
    }

    /// The step a mouse wheel's notch makes: rolling up or left brings earlier albums, down or
    /// right later ones, as content follows the wheel. `delta` is the larger of the event's two
    /// deltas, in its own sign; 0 makes no step.
    public static func notch(_ delta: Double) -> Int {
        delta > 0 ? -1 : (delta < 0 ? 1 : 0)
    }
}

/// A trackpad's (or a Magic Mouse's) scroll: it moves the shelf as a drag does while the fingers
/// are down, and flings it from their speed when they lift. The system's own momentum events
/// that follow are left out: `ShelfFling` coasts instead, and lands on a whole record.
public struct ShelfWheel: Equatable, Sendable {
    /// Where the shelf was when the fingers touched down.
    public let start: Double
    /// How far the fingers have moved, in points; positive is to the right.
    public private(set) var translation: Double = 0
    /// Recent deltas and when they came, for the speed at release.
    private var samples: [Sample] = []

    struct Sample: Equatable, Sendable {
        let time: Double
        let delta: Double
    }

    /// The deltas this many seconds before the release give its speed.
    static let velocityWindow = 0.08
    /// Fingers that rested this long before lifting release with no speed.
    static let restBeforeRelease = 0.1

    public init(from start: Double) {
        self.start = start
    }

    /// Moves by `delta` points at `time` (seconds, any clock) and returns the new position, with
    /// the same resistance past the ends as a drag.
    public mutating func scroll(by delta: Double, at time: Double, pointsPerRecord: Double, count: Int) -> Double {
        translation += delta
        samples.append(Sample(time: time, delta: delta))
        samples.removeAll { time - $0.time > Self.velocityWindow }
        return position(pointsPerRecord: pointsPerRecord, count: count)
    }

    /// Where the fingers have put the shelf.
    public func position(pointsPerRecord: Double, count: Int) -> Double {
        ShelfDrag.position(from: start, translation: translation, pointsPerRecord: pointsPerRecord, count: count)
    }

    /// The fingers' speed at `time`, in points a second; 0 when they rested before lifting.
    public func velocity(at time: Double) -> Double {
        guard let last = samples.last, time - last.time <= Self.restBeforeRelease else { return 0 }
        let recent = samples.filter { time - $0.time <= Self.velocityWindow }
        guard let first = recent.first else { return 0 }
        // The span the deltas cover: from just before the first to the release, at least one
        // event's worth (about 1/120 s), so a single delta doesn't read as an infinite speed.
        let span = max(time - first.time, 1.0 / 120)
        return recent.reduce(0) { $0 + $1.delta } / span
    }

    /// The fling when the fingers lift at `time`: on with their speed, onto a whole record.
    public func release(at time: Double, pointsPerRecord: Double, count: Int) -> ShelfFling {
        let from = position(pointsPerRecord: pointsPerRecord, count: count)
        let velocity = pointsPerRecord > 0 ? -self.velocity(at: time) / pointsPerRecord : 0
        return ShelfFling(from: from, velocity: velocity, count: count)
    }
}

extension ShelfGeometry {
    /// The record under a point, for the pointer's hover tip and clicks: `x` and `y` in points
    /// from the middle spine's centre, at the shelf's centre line. A record covers its spine and
    /// the part of its cover that shows; where two overlap, the one nearer the middle is in
    /// front. `nil` over the gaps above and below the records and past the ends.
    ///
    /// - Parameters:
    ///   - position: the index of the album in the middle; a fraction mid-roll.
    ///   - count: how many albums the shelf has.
    ///   - reach: how far out records show (`reach(inWidth:)`), to look at those only.
    public func record(atX x: Double, y: Double, position: Double, count: Int, reach: Double) -> Int? {
        var best: (index: Int, z: Double)?
        for index in ShelfWindow.indices(around: position, reach: reach, count: count) {
            let placement = record(at: Double(index) - position)
            guard abs(y) <= placement.size / 2 else { continue }
            let low = min(placement.spineOuterEdge, placement.coverInnerEdge)
            let high = max(placement.spineOuterEdge, placement.coverInnerEdge)
            // The middle record's cover is edge-on: its spine is all of it.
            let spineLow = placement.x - placement.spineWidth / 2
            let spineHigh = placement.x + placement.spineWidth / 2
            let inside = (x >= low && x <= high) || (x >= spineLow && x <= spineHigh)
            if inside, best.map({ placement.zIndex > $0.z }) ?? true {
                best = (index, placement.zIndex)
            }
        }
        return best?.index
    }
}
