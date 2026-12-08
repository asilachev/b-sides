import Foundation

/// What the Mac's album card says about an album beyond its title and artist (#151): the line of
/// facts under the artist, the format of its files, its length, and its tracks by disc. In
/// capitals, for the mono face, as the rest of the interface's metadata (docs/design.md → Look).
public enum AlbumCardFacts {
    /// "1994 · TRIP-HOP · GO! BEAT · FLAC", leaving out what the album doesn't have.
    public static func meta(year: Int?, genre: String?, label: String?, tracks: [Track]) -> String {
        var parts: [String] = []
        if let year { parts.append(String(year)) }
        if let genre, !genre.isEmpty { parts.append(genre.uppercased()) }
        if let label, !label.isEmpty { parts.append(label.uppercased()) }
        if let format = format(of: tracks) { parts.append(format) }
        return parts.joined(separator: " · ")
    }

    /// The tracks' format: "FLAC" for lossless files, "MP3 320 KBPS" when every lossy file has
    /// the same bitrate, "MP3" when they differ, and "FLAC + MP3" for an album of mixed files,
    /// the commonest first. `nil` when no track says.
    public static func format(of tracks: [Track]) -> String? {
        var counts: [String: Int] = [:]
        var order: [String] = []
        for track in tracks {
            guard let codec = track.codec?.lowercased(), !codec.isEmpty else { continue }
            if counts[codec] == nil { order.append(codec) }
            counts[codec, default: 0] += 1
        }
        guard !order.isEmpty else { return nil }
        if order.count > 1 {
            // Stable for a tie: the first met goes first.
            let ranked = order.enumerated().sorted { a, b in
                let (ca, cb) = (counts[a.element] ?? 0, counts[b.element] ?? 0)
                return ca != cb ? ca > cb : a.offset < b.offset
            }
            return ranked.map { $0.element.uppercased() }.joined(separator: " + ")
        }
        let codec = order[0]
        if TrackFormat.lossless.contains(codec) { return codec.uppercased() }
        let bitrates = Set(tracks.compactMap(\.bitrate).filter { $0 > 0 })
        if bitrates.count == 1, let bitrate = bitrates.first { return "\(codec.uppercased()) \(bitrate) KBPS" }
        return codec.uppercased()
    }

    /// "12 TRACKS · 48 MIN", "2 DISCS · 22 TRACKS · 1 HR 32 MIN"; the length only when every
    /// track has one, so it never reads short.
    public static func length(of tracks: [Track]) -> String {
        var parts: [String] = []
        let discs = Set(tracks.compactMap(\.discNumber))
        if discs.count > 1 { parts.append("\(discs.count) DISCS") }
        parts.append(tracks.count == 1 ? "1 TRACK" : "\(tracks.count) TRACKS")
        let durations = tracks.compactMap(\.duration)
        if !tracks.isEmpty, durations.count == tracks.count {
            let minutes = Int((durations.reduce(0, +) / 60).rounded())
            parts.append(minutes >= 60 ? "\(minutes / 60) HR \(minutes % 60) MIN" : "\(max(minutes, 1)) MIN")
        }
        return parts.joined(separator: " · ")
    }

    /// One disc of an album's track list.
    public struct Disc: Hashable, Sendable, Identifiable {
        /// The disc's number; `nil` for an album of one disc, which needs no head.
        public let number: Int?
        public let tracks: [Track]
        public var id: Int { number ?? 0 }
    }

    /// The tracks by disc, in the order they came: one group with no number for an album of one
    /// disc, so the card draws a head per disc only when there are several.
    public static func discs(_ tracks: [Track]) -> [Disc] {
        let numbers = tracks.map { $0.discNumber ?? 1 }
        guard Set(numbers).count > 1 else { return tracks.isEmpty ? [] : [Disc(number: nil, tracks: tracks)] }
        var discs: [Disc] = []
        for (track, number) in zip(tracks, numbers) {
            if let last = discs.last, last.number == number {
                discs[discs.count - 1] = Disc(number: number, tracks: last.tracks + [track])
            } else {
                discs.append(Disc(number: number, tracks: [track]))
            }
        }
        return discs
    }
}
