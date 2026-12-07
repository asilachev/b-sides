import Foundation

/// What a `TrackSource` needs to know about a track to play it and show it (#43).
public struct TrackInfo: Hashable, Sendable {
    public var ratingKey: String
    public var title: String
    public var artist: String
    public var album: String
    /// In seconds.
    public var duration: Double?
    /// The file to stream; `nil` when the track has none.
    public var part: PlexStream.Part?

    public init(
        ratingKey: String, title: String, artist: String, album: String, duration: Double?,
        part: PlexStream.Part?
    ) {
        self.ratingKey = ratingKey
        self.title = title
        self.artist = artist
        self.album = album
        self.duration = duration
        self.part = part
    }

    /// A track as Plex lists it: the album's artist unless the track has its own, and the
    /// duration in seconds rather than Plex's milliseconds.
    public init(_ track: PlexTrack) {
        self.init(
            ratingKey: track.ratingKey, title: track.title, artist: track.artist ?? "",
            album: track.parentTitle ?? "", duration: track.duration.map { Double($0) / 1000 },
            part: PlexStream.Part(track))
    }
}

/// The tracks the app has listed, such as an album it just played, by rating key, so a source
/// can start them without asking the server again (#43). Rating keys belong to one server, so
/// the catalog is emptied when the library changes.
public actor TrackCatalog {
    private var tracks: [String: TrackInfo] = [:]

    public init() {}

    public func remember(_ infos: [TrackInfo]) {
        for info in infos { tracks[info.ratingKey] = info }
    }

    public func info(for ratingKey: String) -> TrackInfo? {
        tracks[ratingKey]
    }

    public func forgetAll() {
        tracks = [:]
    }
}
