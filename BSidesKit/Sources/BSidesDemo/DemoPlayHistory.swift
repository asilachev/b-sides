import BSidesKit
import Foundation

/// A made-up listening history over the demo library (#130), for tests, the Statistics screen's
/// screenshots and `-BSidesDemoHistory`. The same seed and date make the same history on every
/// run, so screenshots don't change between runs.
///
/// It listens like a person: most evenings and weekend afternoons, a few favourite albums far more
/// than the rest, whole albums in order with some tracks skipped, quiet weeks now and then, and
/// tastes that drift from season to season.
public enum DemoPlayHistory {
    /// - Parameters:
    ///   - days: how far back the history goes from `now`.
    ///   - scale: roughly how many plays a listening day holds.
    public static func make(
        library: DemoPlexLibrary = DemoPlexLibrary(), now: Date, days: Int = 760, scale: Double = 1,
        seed: UInt64 = 2026, timeZone: TimeZone = .current
    ) async -> [PlayRecord] {
        let albums = library.allAlbums
        var tracks: [String: [PlexTrack]] = [:]
        for album in albums {
            tracks[album.ratingKey] = (try? await library.tracks(album: album.ratingKey)) ?? []
        }
        var random = SplitMix(seed: seed)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let today = calendar.startOfDay(for: now)
        // Favourites: a few albums take most of the plays, as in a real library.
        let weights = albums.indices.map { _ in pow(random.unit(), 3.2) }
        var plays: [PlayRecord] = []

        for back in stride(from: days - 1, through: 0, by: -1) {
            guard let day = calendar.date(byAdding: .day, value: -back, to: today) else { continue }
            let weekday = calendar.component(.weekday, from: day)  // 1 is Sunday
            let weekend = weekday == 1 || weekday == 7
            // A quiet stretch now and then, and busier winters.
            let week = back / 7
            if week % 11 == 4 && random.unit() < 0.8 { continue }
            let month = calendar.component(.month, from: day)
            let season = 0.55 + 0.25 * cos(Double(month - 1) / 12 * 2 * .pi)
            guard random.unit() < (weekend ? 0.92 : 0.7) * (0.6 + season * 0.6) else { continue }

            let sessions = weekend ? 1 + random.below(3) : 1 + random.below(2)
            for _ in 0..<sessions {
                let hour = weekend
                    ? [10, 11, 13, 14, 15, 16, 17, 20, 21, 22][random.below(10)]
                    : [7, 8, 8, 12, 18, 19, 20, 20, 21, 21, 22, 23][random.below(12)]
                var start = day.addingTimeInterval(Double(hour) * 3_600 + Double(random.below(3_000)))
                if start > now { continue }
                // Tastes drift: the favourites rotate by season.
                let shift = (month / 4) * 7
                let pick = pickWeighted(weights, shift: shift, random: &random)
                let album = albums[pick]
                let albumTracks = tracks[album.ratingKey] ?? []
                let count = Int((Double(albumTracks.count) * (0.4 + random.unit() * 0.6) * scale).rounded())
                for track in albumTracks.prefix(max(1, count)) {
                    let info = TrackInfo(track)
                    let length = info.duration ?? 210
                    let skipped = random.unit() < 0.14
                    let heard = skipped ? max(6, length * random.unit() * 0.5) : length
                    plays.append(PlayRecord(
                        id: random.uuid(), trackKey: info.ratingKey, title: info.title,
                        artist: info.artist.isEmpty ? album.parentTitle ?? "" : info.artist,
                        album: info.album.isEmpty ? album.title : info.album,
                        albumKey: album.ratingKey, genre: album.genres.first?.tag,
                        library: PlayRecord.demoLibrary, startedAt: start, listened: heard.rounded(),
                        duration: length, finished: !skipped))
                    start = start.addingTimeInterval(heard + 2)
                    if start > now { break }
                }
            }
        }
        return plays
    }

    private static func pickWeighted(_ weights: [Double], shift: Int, random: inout SplitMix) -> Int {
        let total = weights.reduce(0, +)
        var target = random.unit() * total
        for (index, weight) in weights.enumerated() {
            target -= weight
            if target <= 0 { return (index + shift) % weights.count }
        }
        return (weights.count - 1 + shift) % weights.count
    }
}

/// SplitMix64: small, fast and the same everywhere, unlike the system's generator.
private struct SplitMix {
    var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }

    mutating func below(_ bound: Int) -> Int { Int(next() % UInt64(bound)) }

    mutating func uuid() -> UUID {
        let a = next(), b = next()
        var bytes = [UInt8](repeating: 0, count: 16)
        for i in 0..<8 {
            bytes[i] = UInt8(truncatingIfNeeded: a >> (8 * i))
            bytes[8 + i] = UInt8(truncatingIfNeeded: b >> (8 * i))
        }
        bytes[6] = (bytes[6] & 0x0F) | 0x40
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }
}
