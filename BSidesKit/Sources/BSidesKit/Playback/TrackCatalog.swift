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
    /// The album's rating key, for its cover in the Mac's Now Playing and queue (#70).
    public var albumID: String?
    /// Its number on the album, which the queue shows (#70).
    public var trackNumber: Int?

    public init(
        ratingKey: String, title: String, artist: String, album: String, duration: Double?,
        part: PlexStream.Part?, albumID: String? = nil, trackNumber: Int? = nil
    ) {
        self.ratingKey = ratingKey
        self.title = title
        self.artist = artist
        self.album = album
        self.duration = duration
        self.part = part
        self.albumID = albumID
        self.trackNumber = trackNumber
    }

    /// A track as Plex lists it: the album's artist unless the track has its own, and the
    /// duration in seconds rather than Plex's milliseconds.
    public init(_ track: PlexTrack) {
        self.init(
            ratingKey: track.ratingKey, title: track.title, artist: track.artist ?? "",
            album: track.parentTitle ?? "", duration: track.duration.map { Double($0) / 1000 },
            part: PlexStream.Part(track), albumID: track.parentRatingKey, trackNumber: track.index)
    }

    /// A track from the library cache, with its album for the album's title and the artist a
    /// track without its own takes (#127: smart playlists play cached tracks).
    public init(_ track: Track, album: Album?) {
        self.init(
            ratingKey: track.id, title: track.title,
            artist: track.artistName ?? album?.artistName ?? "", album: album?.title ?? "",
            duration: track.duration,
            part: track.streamPath.map {
                PlexStream.Part(key: $0, container: track.container, audioCodec: track.codec)
            },
            albumID: track.albumID ?? album?.id, trackNumber: track.trackNumber)
    }
}

/// The tracks the app has listed, such as an album it just played, by rating key, so a source
/// can start them without asking the server again (#43). Rating keys belong to one server, so
/// the catalog is emptied when the library changes.
public actor TrackCatalog {
    private var tracks: [String: TrackInfo] = [:]
    /// The albums `infos(for:learningAlbum:from:)` listed, so it asks for each one once.
    private var learnedAlbums: Set<String> = []
    /// The tracks it asked the library for by key, so a track the server doesn't have isn't
    /// asked for again and again.
    private var askedTracks: Set<String> = []

    public init() {}

    public func remember(_ infos: [TrackInfo]) {
        for info in infos { tracks[info.ratingKey] = info }
    }

    public func info(for ratingKey: String) -> TrackInfo? {
        tracks[ratingKey]
    }

    /// What the catalog knows of `items`, after listing `album`'s tracks from `library` when
    /// any of them is missing, as when the queue comes back at launch before anything was listed
    /// (#70: the Mac's Up Next). One request covers a whole album, and each album is asked for
    /// once. Tracks still missing, such as queued ones from other albums, are then asked for by
    /// key, all in one request (#81). A failed request leaves the tracks unknown, to ask again
    /// next time.
    public func infos(
        for items: [String], learningAlbum album: String?, from library: (any PlexLibrary)?
    ) async -> [String: TrackInfo] {
        if let album, let library, !learnedAlbums.contains(album),
            items.contains(where: { tracks[$0] == nil })
        {
            learnedAlbums.insert(album)
            if let listed = try? await library.tracks(album: album) {
                remember(listed.map(TrackInfo.init))
            }
        }
        if let library {
            var missing: [String] = []
            for item in items where tracks[item] == nil && !askedTracks.contains(item) && !missing.contains(item) {
                missing.append(item)
            }
            if !missing.isEmpty, let found = try? await library.tracks(ratingKeys: missing) {
                askedTracks.formUnion(missing)
                remember(found.map(TrackInfo.init))
            }
        }
        return items.reduce(into: [:]) { result, item in result[item] = tracks[item] }
    }

    public func forgetAll() {
        tracks = [:]
        learnedAlbums = []
        askedTracks = []
    }
}
