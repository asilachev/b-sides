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

    @Test("With fewer levels than bars, each bar takes the level under its middle")
    func stretchesFewLevels() {
        #expect(Seekprint.resampled([-10, -20], to: 4) == [-10, -10, -20, -20])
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

    // MARK: Heights

    @Test("The loudest bar is full height and the quietest the shortest")
    func scalesBetweenQuietestAndLoudest() {
        let heights = Seekprint.scaled([-20, -10, -15])
        #expect(heights[0] == Seekprint.minimumHeight)
        #expect(heights[1] == 1)
        #expect(abs(heights[2] - (Seekprint.minimumHeight + (1 - Seekprint.minimumHeight) / 2)) < 1e-9)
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

    // MARK: Played and seeking

    @Test("A bar is played once playback reaches its middle, as the frame's 1:35 of 4:11 shows 19 of 50")
    func playedBars() {
        #expect(Seekprint.playedBars(atFraction: 95.0 / 251.0, count: 50) == 19)
        #expect(Seekprint.playedBars(atFraction: 0, count: 50) == 0)
        #expect(Seekprint.playedBars(atFraction: 0.009, count: 50) == 0)
        #expect(Seekprint.playedBars(atFraction: 0.01, count: 50) == 1)
        #expect(Seekprint.playedBars(atFraction: 1, count: 50) == 50)
        #expect(Seekprint.playedBars(atFraction: 1.5, count: 50) == 50)
        #expect(Seekprint.playedBars(atFraction: .nan, count: 50) == 0)
        #expect(Seekprint.playedBars(atFraction: 0.5, count: 0) == 0)
    }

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
