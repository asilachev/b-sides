import Foundation
import Testing

@testable import BSidesKit

/// #79: the seekprint, the scrubber drawn from the track's loudness (frame `Mac · Shelf` →
/// Inspector Seekprint).
@Suite("Seekprint")
struct SeekprintTests {
    // MARK: Resampling

    @Test("Levels are averaged into as many bars as fit")
    func averagesIntoBars() {
        let levels: [Double] = [-10, -20, -30, -40, -12, -14]
        #expect(Seekprint.resampled(levels, to: 3) == [-15, -35, -13])
        #expect(Seekprint.resampled(levels, to: 1) == [-21])
    }

    @Test("With fewer levels than bars, the shape stretches along a line between them, not in steps")
    func stretchesFewLevels() {
        // Bar middles at 0.25, 0.75, 1.25, 1.75 levels; level i's middle is at i + 0.5.
        #expect(Seekprint.resampled([-10, -20], to: 4) == [-10, -12.5, -17.5, -20])
        #expect(Seekprint.resampled([-7], to: 3) == [-7, -7, -7])
    }

    @Test("Bars that don't divide the levels evenly still cover every level once in order")
    func unevenSpans() {
        let levels = (0..<200).map { -Double($0) / 10 }
        let bars = Seekprint.resampled(levels, to: 50)
        #expect(bars.count == 50)
        #expect(bars == bars.sorted(by: >))
        let seven = Seekprint.resampled(Array(levels.prefix(10)), to: 7)
        #expect(seven.count == 7)
        #expect(seven.first == -0.05)
    }

    @Test("No levels, no bars, and levels that aren't numbers are left out")
    func emptyAndInvalidLevels() {
        #expect(Seekprint(levels: [], bars: 50).heights.isEmpty)
        #expect(Seekprint(levels: [-10, -20], bars: 0).heights.isEmpty)
        #expect(Seekprint.resampled([.nan, -10, .infinity], to: 2) == [-10, -10])
    }

    // MARK: Smoothing (#97)

    @Test("Smoothing keeps every bar and stays between the quietest and the loudest level")
    func smoothingKeepsLengthAndRange() {
        let levels: [Double] = [-30, -8, -25, -6, -40, -12, -12, -9, -33, -7, -20]
        for spread in [0.5, 1.0, 2.5, 10.0] {
            let smoothed = Seekprint.smoothed(levels, spread: spread)
            #expect(smoothed.count == levels.count)
            #expect(smoothed.allSatisfy { $0 >= -40 && $0 <= -6 })
        }
    }

    @Test("Smoothing softens jumps between neighbouring bars into a gentle envelope")
    func smoothingSoftensJumps() {
        let jagged = (0..<60).map { $0.isMultiple(of: 2) ? -30.0 : -6.0 }
        let smoothed = Seekprint.smoothed(jagged, spread: 1)
        let biggestJump = zip(smoothed, smoothed.dropFirst()).map { abs($0 - $1) }.max() ?? 0
        #expect(biggestJump < 4)
        // A step stays a step, only rounded: quiet on one side, loud on the other.
        let step = Seekprint.smoothed(Array(repeating: -30.0, count: 20) + Array(repeating: -6.0, count: 20), spread: 1)
        #expect(abs(step[0] - -30) < 0.01 && abs(step[39] - -6) < 0.01)
        #expect(zip(step, step.dropFirst()).allSatisfy { $1 >= $0 - 1e-9 })
    }

    @Test("Smoothing leaves a level that's the same throughout, too few levels and no spread alone")
    func smoothingEdgeCases() {
        #expect(Seekprint.smoothed([-12, -12, -12], spread: 2) == [-12, -12, -12])
        #expect(Seekprint.smoothed([-5], spread: 2) == [-5])
        #expect(Seekprint.smoothed([], spread: 2) == [])
        #expect(Seekprint.smoothed([-5, -9], spread: 0) == [-5, -9])
    }

    @Test("Real levels draw through the same smoothing, so a seekprint's heights are a gentle envelope")
    func seekprintSmoothsLevels() {
        // Levels as rough as a server's might be.
        var seed: UInt64 = 7
        let levels = (0..<128).map { _ -> Double in
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return -30 + Double(seed >> 40) / Double(1 << 24) * 24
        }
        let print = Seekprint(levels: levels, bars: 86)
        let raw = Seekprint.scaled(Seekprint.resampled(levels, to: 86))
        #expect(print.count == 86)
        func roughness(_ heights: [Double]) -> Double {
            zip(heights, heights.dropFirst()).reduce(0) { $0 + abs($1.0 - $1.1) }
        }
        #expect(roughness(print.heights) < roughness(raw) * 0.7)
        #expect(print.heights.allSatisfy { $0 >= Seekprint.minimumHeight && $0 <= 1 })
    }

    // MARK: Heights

    @Test("The loudest bar is full height and the quietest the shortest, eased in between")
    func scalesBetweenQuietestAndLoudest() {
        let heights = Seekprint.scaled([-20, -10, -15])
        #expect(heights[0] == Seekprint.minimumHeight)
        #expect(heights[1] == 1)
        let halfway = Seekprint.minimumHeight + (1 - Seekprint.minimumHeight) * pow(0.5, Seekprint.ease)
        #expect(abs(heights[2] - halfway) < 1e-9)
        // The ease opens up the loud part: halfway in decibels sits below halfway in height.
        #expect(heights[2] < (1 + Seekprint.minimumHeight) / 2)
    }

    @Test("Anything 30 dB below the loudest moment draws the shortest bar")
    func floorsAtTheDynamicRange() {
        let heights = Seekprint.scaled([0, -30, -80])
        #expect(heights == [1, Seekprint.minimumHeight, Seekprint.minimumHeight])
    }

    @Test("A track at one loudness throughout draws bars at half height")
    func flatTrack() {
        #expect(Seekprint.scaled([-12, -12, -12]) == [0.5, 0.5, 0.5])
    }

    // MARK: Layout and the played part (#97)

    @Test("Fine bars fill the row: 2 pt wide and 1.5 pt apart, about 85 in the inspector")
    func layoutFitsFineBars() {
        let layout = SeekprintLayout(width: 300, barWidth: 2, gap: 1.5)
        #expect(layout.count == 86)
        #expect(abs(layout.x(ofBar: layout.count - 1) + layout.barWidth - 300) < 1e-9)
        #expect(layout.barWidth >= 2 && layout.barWidth < 2.1)
        #expect(SeekprintLayout(width: 0, barWidth: 2, gap: 1.5).count == 1)
        #expect(SeekprintLayout(width: .nan, barWidth: 2, gap: 1.5).count == 1)
    }

    @Test("Bars left of the playhead are played, bars right of it aren't, and the one under it fills partway")
    func playedShareIncludingPartialBar() {
        // Four 10 pt bars 10 pt apart: bar 1 runs from 20 to 30.
        let layout = SeekprintLayout(width: 70, barWidth: 10, gap: 10)
        #expect(layout.count == 4)
        let fraction = 25.0 / 70.0
        #expect(layout.played(ofBar: 0, atFraction: fraction) == 1)
        #expect(abs(layout.played(ofBar: 1, atFraction: fraction) - 0.5) < 1e-9)
        #expect(layout.played(ofBar: 2, atFraction: fraction) == 0)
        // In a gap, the bar before is whole and the next one untouched.
        #expect(layout.played(ofBar: 1, atFraction: 35.0 / 70.0) == 1)
        #expect(layout.played(ofBar: 2, atFraction: 35.0 / 70.0) == 0)
    }

    @Test("Nothing is played at the start, everything at the end, and the fraction stays inside the track")
    func playedShareAtTheEnds() {
        let layout = SeekprintLayout(width: 300, barWidth: 2, gap: 1.5)
        let all = 0..<layout.count
        #expect(all.allSatisfy { layout.played(ofBar: $0, atFraction: 0) == 0 })
        #expect(all.allSatisfy { layout.played(ofBar: $0, atFraction: 1) == 1 })
        #expect(all.allSatisfy { layout.played(ofBar: $0, atFraction: 1.5) == 1 })
        #expect(all.allSatisfy { layout.played(ofBar: $0, atFraction: .nan) == 0 })
    }

    @Test("The accent glides: the played total grows smoothly with the position, never by a whole bar")
    func playedShareGlides() {
        let layout = SeekprintLayout(width: 300, barWidth: 2, gap: 1.5)
        func total(_ fraction: Double) -> Double {
            (0..<layout.count).reduce(0) { $0 + layout.played(ofBar: $1, atFraction: fraction) }
        }
        let steps = (0...3000).map { total(Double($0) / 3000) }
        let biggest = zip(steps, steps.dropFirst()).map { $1 - $0 }.max() ?? 0
        #expect(biggest < 0.1)
        #expect(steps == steps.sorted())
    }

    // MARK: Seeking

    @Test("A click or a drag lands where it points, never outside the track")
    func clickFraction() {
        #expect(Seekprint.fraction(atX: 75, width: 300) == 0.25)
        #expect(Seekprint.fraction(atX: -10, width: 300) == 0)
        #expect(Seekprint.fraction(atX: 400, width: 300) == 1)
        #expect(Seekprint.fraction(atX: 10, width: 0) == 0)
    }

    @Test("The arrow keys and VoiceOver move the position ten seconds, inside the track")
    func steps() {
        #expect(PlaybackTimes(elapsed: 95, duration: 251).seconds(steppedBy: 1) == 105)
        #expect(PlaybackTimes(elapsed: 95, duration: 251).seconds(steppedBy: -1) == 85)
        #expect(PlaybackTimes(elapsed: 4, duration: 251).seconds(steppedBy: -1) == 0)
        #expect(PlaybackTimes(elapsed: 248, duration: 251).seconds(steppedBy: 1) == 251)
        #expect(PlaybackTimes(elapsed: 10, duration: nil).seconds(steppedBy: 1) == nil)
    }
}
