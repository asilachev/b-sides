import Foundation

/// The seekprint (frame `Mac · Shelf` → Inspector Seekprint, #79): the scrubber drawn as a row of
/// bars from the track's loudness, the part already played in the accent.
///
/// The levels come from Plex's loudness analysis (`/library/streams/{id}/levels`, docs/research.md
/// → Plex API → Loudness levels) in decibels, as many as were asked for; the seekprint averages
/// them into as many bars as fit, scales them between the track's own quietest and loudest, and
/// says which bars are played and where a click lands.
public struct Seekprint: Hashable, Sendable {
    /// The shortest bar, as a share of the full height, so silence still shows a mark to click
    /// (the frame's quietest bar is 5 pt of 30).
    public static let minimumHeight = 0.16
    /// How many decibels below the track's loudest moment the bars reach down: quieter than that
    /// draws the shortest bar. Loudness levels of music span about this much.
    public static let dynamicRange = 30.0

    /// Each bar's height, from `minimumHeight` to 1, in the track's order.
    public let heights: [Double]

    /// - Parameters:
    ///   - levels: the track's loudness, in decibels, evenly spread over its length.
    ///   - bars: how many bars to draw.
    public init(levels: [Double], bars: Int) {
        heights = Self.scaled(Self.resampled(levels, to: bars))
    }

    /// The bars a seekprint of `count` bars draws, empty without levels.
    public var count: Int { heights.count }

    /// How many bars, from the left, are played at `fraction` of the track: a bar is played once
    /// playback reaches its middle, so the first one lights up a little way in and the last one
    /// just before the end.
    public func playedBars(atFraction fraction: Double) -> Int {
        Self.playedBars(atFraction: fraction, count: count)
    }

    public static func playedBars(atFraction fraction: Double, count: Int) -> Int {
        guard count > 0, fraction.isFinite else { return 0 }
        let clamped = min(max(fraction, 0), 1)
        // Bar i's middle is at (i + 0.5) / count; it's played when the fraction is at or past it.
        return min(max(Int((clamped * Double(count) + 0.5).rounded(.down)), 0), count)
    }

    /// Where a click or a drag at `x` points into a seekprint `width` wide lands, from 0 to 1.
    public static func fraction(atX x: Double, width: Double) -> Double {
        guard width > 0, x.isFinite else { return 0 }
        return min(max(x / width, 0), 1)
    }

    /// `levels` averaged into `count` bars of equal length. With fewer levels than bars, each bar
    /// takes the level under its middle, so the shape stretches rather than leaving gaps.
    /// Levels that aren't numbers are left out.
    public static func resampled(_ levels: [Double], to count: Int) -> [Double] {
        let levels = levels.filter(\.isFinite)
        guard count > 0, !levels.isEmpty else { return [] }
        let n = levels.count
        return (0..<count).map { bar in
            let lower = Double(bar) * Double(n) / Double(count)
            let upper = Double(bar + 1) * Double(n) / Double(count)
            let first = Int(lower.rounded(.down))
            let last = min(Int(upper.rounded(.up)), n)
            guard last - first > 1 else {
                return levels[min(Int((lower + upper) / 2), n - 1)]
            }
            let span = levels[first..<last]
            return span.reduce(0, +) / Double(span.count)
        }
    }

    /// Decibels to heights: the loudest bar is full height, anything `dynamicRange` below it or
    /// quieter is the shortest. A track that's the same loudness throughout draws bars at half
    /// height, since there's no shape to show.
    public static func scaled(_ decibels: [Double]) -> [Double] {
        guard let loudest = decibels.max(), let quietest = decibels.min() else { return [] }
        let floor = max(quietest, loudest - dynamicRange)
        let range = loudest - floor
        guard range > 0.001 else { return decibels.map { _ in 0.5 } }
        return decibels.map { level in
            let share = min(max((level - floor) / range, 0), 1)
            return minimumHeight + (1 - minimumHeight) * share
        }
    }
}
