import Foundation

/// How a track's file is made and how it reaches the player, for the badge under Now Playing's
/// cover (frame `Mac · Shelf` → Inspector Title Block, #78): "FLAC 16/44.1 · DIRECT".
///
/// The codec, bit depth and sample rate come from the file's audio `Stream`, which Plex lists for
/// one track (`/library/metadata/{key}`) but not always in an album's track list; the bitrate and
/// codec fall back to the `Media`'s. Whether it plays directly is `PlexStream.canPlayDirectly`,
/// the same rule the player follows.
public struct TrackFormat: Hashable, Sendable {
    public enum Delivery: Hashable, Sendable {
        /// The file as stored.
        case direct
        /// Through the server's transcoder, as AAC.
        case transcoded
    }

    /// Plex's codec name, such as `flac`.
    public var codec: String?
    public var bitDepth: Int?
    /// Samples a second, such as 44100.
    public var sampleRate: Int?
    /// In kbps.
    public var bitrate: Int?
    public var delivery: Delivery

    public init(
        codec: String?, bitDepth: Int? = nil, sampleRate: Int? = nil, bitrate: Int? = nil,
        delivery: Delivery
    ) {
        self.codec = codec
        self.bitDepth = bitDepth
        self.sampleRate = sampleRate
        self.bitrate = bitrate
        self.delivery = delivery
    }

    /// The format of the track's first file, as the player picks it; `nil` when it has none.
    public init?(_ track: PlexTrack) {
        guard let media = track.media.first, let part = PlexStream.Part(track) else { return nil }
        let stream = media.parts.first?.audioStream
        self.init(
            codec: stream?.codec ?? media.audioCodec, bitDepth: stream?.bitDepth,
            sampleRate: stream?.samplingRate, bitrate: stream?.bitrate ?? media.bitrate,
            delivery: PlexStream.canPlayDirectly(part) ? .direct : .transcoded)
    }

    /// Codecs that lose nothing, which the badge describes by bit depth and sample rate; the
    /// others by bitrate.
    static let lossless: Set<String> = ["flac", "alac", "wav", "pcm", "aiff", "ape", "wavpack", "dsd"]

    /// "FLAC 16/44.1 · DIRECT", "MP3 320 KBPS · DIRECT", "FLAC 48 KHZ · DIRECT" when the depth
    /// is unknown, "OPUS · TRANSCODED"; in capitals, for the mono face.
    public var badge: String {
        var parts: [String] = []
        if let codec, !codec.isEmpty { parts.append(codec.uppercased()) }
        if let quality { parts.append(quality) }
        let format = parts.joined(separator: " ")
        let delivery = delivery == .direct ? "DIRECT" : "TRANSCODED"
        return format.isEmpty ? delivery : "\(format) · \(delivery)"
    }

    private var quality: String? {
        let isLossless = codec.map { Self.lossless.contains($0.lowercased()) } ?? false
        if isLossless || bitrate == nil {
            if let bitDepth, let sampleRate { return "\(bitDepth)/\(Self.kilohertz(sampleRate))" }
            if let sampleRate { return "\(Self.kilohertz(sampleRate)) KHZ" }
        }
        if let bitrate, bitrate > 0 { return "\(bitrate) KBPS" }
        return nil
    }

    /// 44100 → "44.1", 48000 → "48", 22050 → "22.05".
    static func kilohertz(_ rate: Int) -> String {
        let value = Double(rate) / 1000
        var text = String(format: "%.2f", value)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text
    }
}

/// The user's rating of a track as stars (#78). Plex keeps `userRating` from 0 to 10 and shows
/// it as five stars, so a star is 2 points; `PlexReporter.rate` sends it back the same way.
public enum TrackRating {
    /// Stars from 0 to 5, in halves, for Plex's `userRating`; `nil` when unrated. Plex clears a
    /// rating with -1, which reads as unrated too.
    public static func stars(plexRating: Double?) -> Double? {
        guard let plexRating, plexRating >= 0 else { return nil }
        return min(5, (plexRating).rounded() / 2)
    }

    /// Plex's rating for `stars`, which `PlexReporter.rate` sends: 2 points a star, kept from 0
    /// to 10; `nil` clears it.
    public static func plexRating(stars: Double?) -> Double? {
        stars.map { min(10, max(0, ($0 * 2).rounded())) }
    }

    /// The rating after a click on star `star` (1 to 5): that many stars, or none when the click
    /// is on the rating it already has, as Plexamp and the Music app clear it.
    public static func clicked(_ star: Int, current: Double?) -> Double? {
        let stars = Double(min(max(star, 1), 5))
        return current == stars ? nil : stars
    }
}

/// What Now Playing shows of a track beyond its title (#78): its format and the user's rating.
public struct TrackDetails: Hashable, Sendable {
    public var format: TrackFormat?
    /// Stars from 0 to 5, in halves; `nil` when unrated.
    public var stars: Double?

    public init(format: TrackFormat?, stars: Double?) {
        self.format = format
        self.stars = stars
    }

    public init(_ track: PlexTrack) {
        self.init(format: TrackFormat(track), stars: TrackRating.stars(plexRating: track.userRating))
    }
}

/// The details of the tracks Now Playing showed, fetched once each from the track's own metadata
/// (`/library/metadata/{key}`, which lists its streams) and kept until the library changes.
/// The inspector and the mini player share one request. A failed request isn't remembered.
public actor TrackDetailsStore {
    private let fetch: @Sendable (String) async throws -> PlexTrack
    private var known: [String: TrackDetails] = [:]
    private var pending: [String: Task<TrackDetails?, Never>] = [:]

    /// - Parameter fetch: the track's metadata, such as `PlexServerLibrary.track(ratingKey:)`.
    public init(fetch: @escaping @Sendable (String) async throws -> PlexTrack) {
        self.fetch = fetch
    }

    /// Ratings the user set here, which win over what the server said before.
    private var rated: [String: Double?] = [:]

    public func details(for item: String) async -> TrackDetails? {
        guard var details = await fetched(item) else { return nil }
        if let stars = rated[item] { details.stars = stars }
        return details
    }

    private func fetched(_ item: String) async -> TrackDetails? {
        if let details = known[item] { return details }
        if let task = pending[item] { return await task.value }
        let fetch = fetch
        let task = Task<TrackDetails?, Never> { (try? await fetch(item)).map(TrackDetails.init) }
        pending[item] = task
        let details = await task.value
        pending[item] = nil
        if let details { known[item] = details }
        return details
    }

    /// Keeps the rating the user just set, so the stars hold it before the server has it.
    public func setStars(_ stars: Double?, for item: String) {
        rated[item] = .some(stars)
    }
}
