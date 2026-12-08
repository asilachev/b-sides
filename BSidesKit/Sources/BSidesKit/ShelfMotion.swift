import Foundation

/// How the shelf rolls under a finger and after it lets go (docs/design.md → The shelf →
/// Interaction: "swipe to roll the shelf; it snaps so a record always stands in the middle", #13).
///
/// Positions are in records: the index of the album in the middle, with a fraction mid-swipe.
public enum ShelfDrag {
    /// How far the finger moves for one record: from the middle to the next record's spine, so
    /// the records near the middle follow the finger. With the middle cover facing the viewer
    /// (#85) that is about the width of the cover turning in, a little more than half a record.
    public static func pointsPerRecord(_ geometry: ShelfGeometry) -> Double {
        geometry.record(at: 1).x
    }

    /// How much a drag past either end of the shelf gives: a third of the finger's movement,
    /// fading further out, so the end is felt without the shelf running away.
    static let overscrollResistance = 0.35

    /// The position under a drag: `start` moved by the finger's `translation` in points. Beyond
    /// the first or last album the shelf follows with resistance.
    public static func position(
        from start: Double, translation: Double, pointsPerRecord: Double, count: Int
    ) -> Double {
        guard pointsPerRecord > 0 else { return start }
        // Dragging to the left brings later albums to the middle.
        return rubberBand(start - translation / pointsPerRecord, count: count)
    }

    /// `position` with any part beyond the ends of the shelf reduced, the way an overscroll
    /// gives. Inside the shelf it's unchanged.
    public static func rubberBand(_ position: Double, count: Int) -> Double {
        let last = Double(max(count - 1, 0))
        let excess = position < 0 ? position : (position > last ? position - last : 0)
        guard excess != 0 else { return position }
        // x · r / (1 + |x| · r / 2): about r for a small overscroll, never more than 2 records.
        let r = overscrollResistance
        let given = excess * r / (1 + abs(excess) * r / 2)
        return (position < 0 ? 0 : last) + given
    }
}

/// The shelf after the finger lets go: it carries on with the finger's speed, slows down and
/// comes to rest with a whole record in the middle.
///
/// A fast swipe glides as a scroll view does, its stop chosen in advance at the whole record
/// nearest to where it would coast. It slows along a cubic ease-out, which starts at the
/// finger's speed and lands on the stop with no speed left, in a set time and without
/// overshooting; an exponential slow-down would crawl over the last fraction for seconds. A slow release, a flick against the motion or one
/// beyond an end, settles on the nearest record with a critically damped spring instead.
public struct ShelfFling: Equatable, Sendable {
    /// How long a glide coasts, in seconds: about the distance a scroll view's normal
    /// deceleration covers (`v · 0.998 / (1 − 0.998)` per millisecond ≈ `v · 0.5 s`), a little
    /// shorter because records are big.
    static let coastTime = 0.35
    /// Slower than this, in records a second, a release just settles.
    static let glideThreshold = 1.0
    /// The settling spring's stiffness, `ω` in `e^(−ωt)`: settles in about half a second.
    static let springRate = 14.0
    /// The shortest and longest a glide may take, in seconds: a stop clamped at an end isn't
    /// abrupt, and a slow glide over one record doesn't drag.
    static let glideTimes = 0.2...1.2
    /// Close enough to the stop, in records, to call the motion over.
    static let restTolerance = 0.0005

    enum Curve: Equatable, Sendable {
        /// `x(t) = start + (target − start)(1 − (1 − t/T)³)`, with `T` the duration.
        case glide
        /// `x(t) = target + (d + (v + ω d) t) e^(−ω t)`, with `d = start − target`.
        case spring(velocity: Double)
    }

    /// Where the motion started, in records.
    public let start: Double
    /// The whole record it comes to rest on.
    public let target: Double
    /// How long it takes, in seconds; from then on it's at `target`.
    public let duration: Double
    let curve: Curve

    /// - Parameters:
    ///   - start: the position when the finger lifted, possibly past an end.
    ///   - velocity: the finger's speed, in records a second, in the direction positions grow.
    ///   - count: how many albums the shelf has.
    public init(from start: Double, velocity: Double, count: Int) {
        let last = Double(max(count - 1, 0))
        self.start = start
        let coasted = start + velocity * Self.coastTime
        let stop = min(max(coasted.rounded(), 0), last)
        let distance = stop - start
        if abs(velocity) >= Self.glideThreshold, distance * velocity > 0 {
            // The curve starts at 3 (target − start) / T; T matches it to the finger.
            let time = 3 * distance / velocity
            target = stop
            curve = .glide
            duration = min(max(time, Self.glideTimes.lowerBound), Self.glideTimes.upperBound)
        } else {
            let settle = min(max(start.rounded(), 0), last)
            target = settle
            curve = .spring(velocity: velocity)
            duration = Self.springDuration(offset: start - settle, velocity: velocity)
        }
    }

    /// The position `time` seconds after the finger lifted.
    public func position(at time: Double) -> Double {
        guard time < duration else { return target }
        let t = max(time, 0)
        switch curve {
        case .glide:
            let left = 1 - t / duration
            return start + (target - start) * (1 - left * left * left)
        case .spring(let velocity):
            let w = Self.springRate
            let d = start - target
            return target + (d + (velocity + w * d) * t) * exp(-w * t)
        }
    }

    /// The speed `time` seconds after the finger lifted, in records a second.
    public func velocity(at time: Double) -> Double {
        guard time < duration else { return 0 }
        let t = max(time, 0)
        switch curve {
        case .glide:
            let left = 1 - t / duration
            return 3 * (target - start) / duration * left * left
        case .spring(let velocity):
            let w = Self.springRate
            let d = start - target
            return (velocity - w * (velocity + w * d) * t) * exp(-w * t)
        }
    }

    /// When the spring stays within the rest tolerance: walked in small steps, since the
    /// spring may pass its target once before it settles.
    private static func springDuration(offset d: Double, velocity v: Double) -> Double {
        guard abs(d) > restTolerance || abs(v) > restTolerance else { return 0 }
        let w = springRate
        var t = 0.0
        var lastOutside = 0.0
        while t < 5 {
            let x = (d + (v + w * d) * t) * exp(-w * t)
            if abs(x) > restTolerance { lastOutside = t }
            t += 1.0 / 240
        }
        return lastOutside + 1.0 / 240
    }
}
