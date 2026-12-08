import BSidesKit
import Foundation

/// Made-up loudness for the demo library's seekprint (#79): a song-like shape, quiet intro,
/// verses and louder choruses, a fade out, with a little grain, the same every time for a track.
/// Drawn from the rating key alone; no audio is analysed and nothing real is used.
public struct DemoTrackLevels: TrackLevelsSource {
    public init() {}

    public func levels(for item: String) async -> [Double]? {
        Self.levels(for: item)
    }

    /// `trackLevelsSamples` levels in decibels, between about −40 and −6.
    public static func levels(for item: String, count: Int = trackLevelsSamples) -> [Double] {
        var random = SeededRandom(seed: Self.seed(item))
        // Sections of the song: an intro, then verse and chorus pairs, then an outro.
        let sections = 3 + Int(random.next() * 3)
        let introEnd = 0.04 + random.next() * 0.06
        let outroStart = 0.88 + random.next() * 0.06
        return (0..<count).map { index in
            let t = (Double(index) + 0.5) / Double(count)
            var level: Double
            if t < introEnd {
                level = -34 + 20 * (t / introEnd)
            } else if t > outroStart {
                level = -14 - 26 * ((t - outroStart) / (1 - outroStart))
            } else {
                let phase = (t - introEnd) / (outroStart - introEnd) * Double(sections)
                let isChorus = phase.truncatingRemainder(dividingBy: 1) > 0.55
                level = isChorus ? -9 : -16
            }
            level += (random.next() - 0.5) * 7
            return min(max(level, -42), -4)
        }
    }

    /// FNV-1a over the key's bytes: `Hasher` changes every launch, and this must not.
    static func seed(_ item: String) -> UInt64 {
        item.utf8.reduce(0xcbf2_9ce4_8422_2325) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 }
    }
}

/// A small, fixed sequence of numbers from 0 to 1 (SplitMix64).
private struct SeededRandom {
    var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> Double {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z ^= z >> 31
        return Double(z >> 11) / Double(1 << 53)
    }
}
