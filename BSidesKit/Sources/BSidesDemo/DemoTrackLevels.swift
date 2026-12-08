import BSidesKit
import Foundation

/// Made-up loudness for the demo library's seekprint (#79, #97), shaped like a real song and
/// different for every track: a structure of sections (intro, verses, choruses, maybe a pre-chorus,
/// a bridge or a breakdown, an outro) whose lengths and loudness come from a random sequence seeded
/// by the rating key, with slow wandering, grain, the odd accent or drop, and a fade in and out.
/// Nothing in it repeats on a beat, so no two stretches of a track look alike. The same key gives
/// the same levels every time; no audio is analysed and nothing real is used.
public struct DemoTrackLevels: TrackLevelsSource {
    public init() {}

    public func levels(for item: String) async -> [Double]? {
        Self.levels(for: item)
    }

    /// The quietest and loudest level the demo draws, in decibels.
    public static let range = -42.0 ... -4.0

    /// `count` levels in decibels, within `range`.
    public static func levels(for item: String, count: Int = trackLevelsSamples) -> [Double] {
        guard count > 0 else { return [] }
        var random = SeededRandom(seed: Self.seed(item))
        let sections = Self.sections(&random)
        let base = Self.envelope(sections, count: count)
        let wander = Self.wander(&random, count: count)
        let fadeIn = random.uniform(0.01, 0.05)
        let fadeOut = random.next() < 0.7 ? random.uniform(0.04, 0.12) : random.uniform(0.005, 0.015)
        return (0..<count).map { index in
            let t = (Double(index) + 0.5) / Double(count)
            var level = base[index] + wander[index]
            level += random.gaussian() * 2.0  // grain
            if random.next() < 0.035 { level += random.uniform(1.5, 4) }  // an accent
            if random.next() < 0.02 { level -= random.uniform(4, 10) }  // a drop
            // Fade in from near silence, and out at the end.
            if t < fadeIn { level = mix(-40, level, smoothstep(t / fadeIn)) }
            if t > 1 - fadeOut { level = mix(level, -40, smoothstep((t - (1 - fadeOut)) / fadeOut)) }
            return min(max(level, range.lowerBound), range.upperBound)
        }
    }

    /// A part of the song: where it ends, from 0 to 1, its loudness at its start and its end in
    /// decibels, so a section can build or ease off.
    struct Section {
        var end: Double
        var start: Double
        var finish: Double
    }

    /// The song's sections, their lengths and loudness drawn from `random`.
    static func sections(_ random: inout SeededRandom) -> [Section] {
        // The song's character: how loud its choruses are and how far below them its verses sit.
        let chorus = random.uniform(-10, -6)
        let lift = random.uniform(3, 9)
        let verse = chorus - lift
        // The plan: (loudness at start, at end, relative length).
        var plan: [(Double, Double, Double)] = []
        func add(_ start: Double, _ finish: Double, _ length: Double) {
            plan.append((start, finish, length))
        }
        add(verse - random.uniform(4, 12), verse - random.uniform(1, 5), random.uniform(0.5, 1.6))  // intro
        let rounds = random.next() < 0.3 ? 3 : 2
        let hasPre = random.next() < 0.5
        for round in 0..<rounds {
            // No two rounds alike: each verse, pre-chorus and chorus draws its own length and level.
            let v = verse + random.uniform(-2.5, 2.5) + Double(round) * random.uniform(0, 1.5)
            add(v, v + random.uniform(-1.5, 2.5), random.uniform(1.0, 3.0))
            if hasPre, random.next() < 0.8 {
                add(v + 1, chorus - random.uniform(0.5, 2.5), random.uniform(0.3, 0.9))
            }
            let c = chorus + random.uniform(-2, 1) + Double(round) * random.uniform(0, 0.8)
            add(c, c + random.uniform(-1.2, 1.2), random.uniform(0.8, 2.4))
            if random.next() < 0.25 {
                // An instrumental break between the louder parts.
                let solo = (verse + chorus) / 2 + random.uniform(-2, 2)
                add(solo, solo + random.uniform(-2, 2), random.uniform(0.5, 1.2))
            }
            if round == rounds - 2 {
                // The middle eight: a breakdown that drops out, or a bridge between verse and chorus.
                if random.next() < 0.55 {
                    let low = verse - random.uniform(5, 12)
                    add(low, low + random.uniform(2, 8), random.uniform(0.8, 1.6))
                } else {
                    let mid = (verse + chorus) / 2 + random.uniform(-1, 1)
                    add(mid, mid + random.uniform(-1, 2), random.uniform(0.8, 1.4))
                }
            }
        }
        // A last chorus that lifts, sometimes, then the outro.
        if random.next() < 0.5 {
            let c = chorus + random.uniform(0, 1.5)
            add(c, c, random.uniform(0.8, 1.5))
        }
        add(verse - random.uniform(0, 3), verse - random.uniform(3, 9), random.uniform(0.6, 1.4))
        let total = plan.reduce(0) { $0 + $1.2 }
        var end = 0.0
        return plan.map { start, finish, length in
            end += length / total
            return Section(end: end, start: start, finish: finish)
        }
    }

    /// The sections drawn over `count` levels, each one gliding into the next over a short
    /// stretch rather than stepping.
    static func envelope(_ sections: [Section], count: Int) -> [Double] {
        let raw = (0..<count).map { index -> Double in
            let t = (Double(index) + 0.5) / Double(count)
            var begin = 0.0
            for section in sections {
                if t < section.end || section.end >= 1 - 1e-9 {
                    let share = (t - begin) / max(section.end - begin, 1e-9)
                    return mix(section.start, section.finish, min(max(share, 0), 1))
                }
                begin = section.end
            }
            return sections.last?.finish ?? -20
        }
        return Seekprint.smoothed(raw, spread: Double(count) / 128)
    }

    /// Slow wandering of a decibel or two: a few slow swells at unrelated rates, so they never
    /// line up into a pattern, plus a smoothed random walk.
    static func wander(_ random: inout SeededRandom, count: Int) -> [Double] {
        let swells = (0..<3).map { _ in
            (cycles: random.uniform(1.3, 11.7), phase: random.uniform(0, 2 * .pi), size: random.uniform(0.5, 1.6))
        }
        var walk = 0.0
        return (0..<count).map { index in
            let t = (Double(index) + 0.5) / Double(count)
            walk = walk * 0.86 + random.gaussian() * 0.7
            return walk + swells.reduce(0) { $0 + $1.size * sin(2 * .pi * $1.cycles * t + $1.phase) }
        }
    }

    /// FNV-1a over the key's bytes: `Hasher` changes every launch, and this must not.
    static func seed(_ item: String) -> UInt64 {
        item.utf8.reduce(0xcbf2_9ce4_8422_2325) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 }
    }
}

private func mix(_ a: Double, _ b: Double, _ share: Double) -> Double {
    a + (b - a) * share
}

private func smoothstep(_ x: Double) -> Double {
    let x = min(max(x, 0), 1)
    return x * x * (3 - 2 * x)
}

/// A small, fixed sequence of numbers (SplitMix64).
struct SeededRandom {
    var state: UInt64

    init(seed: UInt64) { state = seed }

    /// From 0 up to 1.
    mutating func next() -> Double {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z ^= z >> 31
        return Double(z >> 11) / Double(1 << 53)
    }

    mutating func uniform(_ low: Double, _ high: Double) -> Double {
        low + (high - low) * next()
    }

    /// A standard normal number (Box–Muller).
    mutating func gaussian() -> Double {
        let u = max(next(), 1e-12)
        return sqrt(-2 * log(u)) * cos(2 * .pi * next())
    }
}
