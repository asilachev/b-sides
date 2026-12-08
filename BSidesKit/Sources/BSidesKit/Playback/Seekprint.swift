import Foundation

/// The seekprint (frame `Mac · Shelf` → Inspector Seekprint, #79): the scrubber drawn as a row of
/// fine bars from the track's loudness, the part already played in the accent.
///
/// The levels come from Plex's loudness analysis (`/library/streams/{id}/levels`, docs/research.md
/// → Plex API → Loudness levels) in decibels, as many as were asked for. The seekprint spreads
/// them over as many bars as fit, smooths them into a gentle envelope, eases them into heights
/// between the track's own quietest and loudest, and says how much of each bar is played and where
/// a click lands (#97). Real levels and the demo's go through the same steps.
public struct Seekprint: Hashable, Sendable {
    /// The shortest bar, as a share of the full height, so silence still shows a mark to click.
    public static let minimumHeight = 0.1
    /// How many decibels below the track's loudest moment the bars reach down: quieter than that
    /// draws the shortest bar. Loudness levels of music span about this much.
    public static let dynamicRange = 30.0
    /// How far each bar's level leans on its neighbours': the spread of the Gaussian, in bars, at
    /// the inspector's hundred or so bars (#97). Wider seekprints spread it over more bars, so the
    /// shape stays the same at every width.
    public static let smoothing = 1.0
    /// The bars `smoothing` is measured at; see there.
    static let referenceBars = 100.0
    /// The ease from decibels to height (#97): a power above 1 opens up the loud part, where most
    /// of a song sits, so verses and choruses differ in height instead of all reaching the top.
    public static let ease = 1.6

    /// Each bar's height, from `minimumHeight` to 1, in the track's order.
    public let heights: [Double]

    /// - Parameters:
    ///   - levels: the track's loudness, in decibels, evenly spread over its length.
    ///   - bars: how many bars to draw.
    public init(levels: [Double], bars: Int) {
        let spread = Self.smoothing * max(Double(bars) / Self.referenceBars, 1)
        heights = Self.scaled(Self.smoothed(Self.resampled(levels, to: bars), spread: spread))
    }

    /// The bars a seekprint of `count` bars draws, empty without levels.
    public var count: Int { heights.count }

    /// Where a click or a drag at `x` points into a seekprint `width` wide lands, from 0 to 1.
    public static func fraction(atX x: Double, width: Double) -> Double {
        guard width > 0, x.isFinite else { return 0 }
        return min(max(x / width, 0), 1)
    }

    /// `levels` spread over `count` bars of equal length. With more levels than bars, each bar
    /// averages the levels under it; with fewer, it takes the line between the two levels nearest
    /// its middle, so the shape stretches smoothly rather than in steps. Levels that aren't
    /// numbers are left out.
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
                // The level i covers [i, i + 1), so its middle sits at i + 0.5.
                let middle = min(max((lower + upper) / 2 - 0.5, 0), Double(n - 1))
                let below = Int(middle.rounded(.down))
                let above = min(below + 1, n - 1)
                let share = middle - Double(below)
                return levels[below] + (levels[above] - levels[below]) * share
            }
            let span = levels[first..<last]
            return span.reduce(0, +) / Double(span.count)
        }
    }

    /// `values` with each one replaced by a Gaussian-weighted average of it and its neighbours,
    /// `spread` values wide (#97). Near the ends the weights that would fall outside are left out,
    /// so the ends don't sag. Every result is a weighted average, so it keeps the length and stays
    /// between the quietest and the loudest value.
    public static func smoothed(_ values: [Double], spread: Double) -> [Double] {
        guard spread > 0, values.count > 1 else { return values }
        let reach = Int((spread * 3).rounded(.up))
        let weights = (0...reach).map { exp(-Double($0 * $0) / (2 * spread * spread)) }
        return values.indices.map { index in
            var total = 0.0
            var weight = 0.0
            for offset in -reach...reach {
                let neighbour = index + offset
                guard values.indices.contains(neighbour) else { continue }
                let w = weights[abs(offset)]
                total += values[neighbour] * w
                weight += w
            }
            return total / weight
        }
    }

    /// Decibels to heights: the loudest bar is full height, anything `dynamicRange` below it or
    /// quieter is the shortest, and in between the share is raised to `ease`. A track that's the
    /// same loudness throughout draws bars at half height, since there's no shape to show.
    public static func scaled(_ decibels: [Double]) -> [Double] {
        guard let loudest = decibels.max(), let quietest = decibels.min() else { return [] }
        let floor = max(quietest, loudest - dynamicRange)
        let range = loudest - floor
        guard range > 0.001 else { return decibels.map { _ in 0.5 } }
        return decibels.map { level in
            let share = min(max((level - floor) / range, 0), 1)
            return minimumHeight + (1 - minimumHeight) * pow(share, ease)
        }
    }
}

/// Where the seekprint's bars sit in a row (#97): fine bars a set gap apart, as many as fit, and
/// how much of each one the playhead has passed, so the accent creeps across the bar under it
/// instead of jumping a bar at a time.
public struct SeekprintLayout: Hashable, Sendable {
    /// The row's width, in points.
    public let width: Double
    /// The space between bars, in points.
    public let gap: Double
    /// How many bars fit.
    public let count: Int
    /// Each bar's width: the asked-for width, stretched a little so the bars fill the row.
    public let barWidth: Double

    public init(width: Double, barWidth: Double, gap: Double) {
        let width = width.isFinite ? max(width, 0) : 0
        self.width = width
        self.gap = gap
        count = max(Int((width + gap) / (barWidth + gap)), 1)
        self.barWidth = max((width - gap * Double(count - 1)) / Double(count), 0)
    }

    /// The left edge of bar `index`.
    public func x(ofBar index: Int) -> Double {
        Double(index) * (barWidth + gap)
    }

    /// How much of bar `index` is played at `fraction` of the track, from 0 to 1: the playhead
    /// sits at `fraction` of the row's width, the same place a click there seeks to, so a bar
    /// left of it is played, one right of it isn't, and the one under it is partly.
    public func played(ofBar index: Int, atFraction fraction: Double) -> Double {
        guard fraction.isFinite, barWidth > 0 else { return 0 }
        // At the very end every bar is played, whatever the rounding of the bars' edges.
        if fraction >= 1 { return 1 }
        let playhead = max(fraction, 0) * width
        return min(max((playhead - x(ofBar: index)) / barWidth, 0), 1)
    }
}
