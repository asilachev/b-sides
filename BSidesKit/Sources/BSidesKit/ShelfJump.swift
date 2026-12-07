import Foundation

/// The shelf rolling to an album the A–Z index picked (docs/design.md → The shelf → The A–Z
/// index: "the A–Z bar and the letters jump to the first album of an initial", #14).
///
/// It rolls rather than cuts, so the eye follows where it went: an ease in and out from where the
/// shelf is to the target, quicker per record the further it goes, so a jump across the whole
/// library takes no longer than `longest`.
public struct ShelfJump: Equatable, Sendable {
    /// A jump of one record, in seconds.
    static let shortest = 0.3
    /// The longest a jump takes, however far.
    static let longest = 0.7

    public let start: Double
    public let target: Double
    /// In seconds; 0 when the shelf is already there.
    public let duration: Double

    public init(from start: Double, to target: Double) {
        self.start = start
        self.target = target
        let distance = abs(target - start)
        // Grows with the logarithm of the distance: 0.3 s for one record, about 0.5 s for ten,
        // the cap from about fifty.
        duration = distance < 0.001 ? 0 : min(Self.shortest + 0.07 * log2(max(distance, 1)), Self.longest)
    }

    /// The position `time` seconds after the jump began; the target from `duration` on.
    public func position(at time: Double) -> Double {
        guard duration > 0, time < duration else { return target }
        let t = max(time, 0) / duration
        // A cubic ease in and out: no jolt at the start, no bump at the end.
        let eased = t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2
        return start + (target - start) * eased
    }
}
