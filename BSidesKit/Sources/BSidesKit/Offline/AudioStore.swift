import Foundation

/// A track's details as the audio store keeps them, so a track on disk plays, and its album
/// lists, with no server (#128).
public struct StoredTrack: Codable, Hashable, Sendable {
    public var ratingKey: String
    public var title: String
    public var artist: String
    public var album: String
    /// The album's rating key, which offline playing and dimming go by.
    public var albumID: String?
    /// In seconds.
    public var duration: Double?
    /// Its number on the album, for the album's order offline.
    public var trackNumber: Int?

    public init(
        ratingKey: String, title: String, artist: String, album: String, albumID: String?,
        duration: Double?, trackNumber: Int?
    ) {
        self.ratingKey = ratingKey
        self.title = title
        self.artist = artist
        self.album = album
        self.albumID = albumID
        self.duration = duration
        self.trackNumber = trackNumber
    }

    public init(_ info: TrackInfo) {
        self.init(
            ratingKey: info.ratingKey, title: info.title, artist: info.artist, album: info.album,
            albumID: info.albumID, duration: info.duration, trackNumber: info.trackNumber)
    }

    /// The details the player and the catalog know a track by. The part is left out: a track on
    /// disk plays from its file.
    public var info: TrackInfo {
        TrackInfo(
            ratingKey: ratingKey, title: title, artist: artist, album: album, duration: duration,
            part: nil, albumID: albumID, trackNumber: trackNumber)
    }
}

/// One track's file in the store.
public struct AudioEntry: Codable, Hashable, Sendable {
    public var track: StoredTrack
    /// The file's path relative to the server's folder, such as `files/1234.flac`. Never an
    /// absolute path: the app's container moves between installs and updates (#128; AGENTS.md →
    /// Ground rules: downloads survive every update).
    public var file: String
    public var bytes: Int64
    public var added: Date
    /// When it last played or was asked for, for evicting the least recently used first.
    public var lastUsed: Date

    public init(track: StoredTrack, file: String, bytes: Int64, added: Date, lastUsed: Date) {
        self.track = track
        self.file = file
        self.bytes = bytes
        self.added = added
        self.lastUsed = lastUsed
    }
}

/// An album the user downloaded (#23): its tracks stay on disk, never evicted, until the user
/// removes it.
public struct DownloadedAlbum: Codable, Hashable, Sendable, Identifiable {
    public var albumID: String
    public var title: String
    public var artist: String
    /// Every track of the album, in its order, with what's needed to fetch and play it.
    public var tracks: [StoredTrack]
    public var added: Date

    public var id: String { albumID }

    public init(albumID: String, title: String, artist: String, tracks: [StoredTrack], added: Date) {
        self.albumID = albumID
        self.title = title
        self.artist = artist
        self.tracks = tracks
        self.added = added
    }
}

/// `manifest.json`'s payload: every file the store holds, by rating key, and the downloads.
struct AudioManifest: Codable, Sendable {
    var entries: [String: AudioEntry] = [:]
    /// Since version 2 (#23), by album rating key.
    var downloads: [String: DownloadedAlbum] = [:]
}

/// The audio on this device for one server: the tracks that played and the ones queued next,
/// kept up to a size limit and evicted least recently used first (#128).
///
/// - **Layout:** `<root>/<server>/manifest.json` and `<root>/<server>/files/<key>.<ext>`; the
///   manifest holds relative paths only, so the files survive the app's container moving.
/// - **Saved data is a promise:** the manifest is versioned (`AudioStore.format`); an older one
///   migrates and a newer one is left alone (AGENTS.md → Ground rules). Files the manifest
///   doesn't know, such as one moved in as the app quit, are removed when the store opens.
/// - **Eviction** (`AudioCachePolicy`): after every addition and every change of the limit,
///   least recently used first, never the tracks served last (`protectedCount`), which may be
///   playing, and never a download's (#23), which the limit doesn't count.
public actor AudioStore {
    public nonisolated let directory: URL
    /// Where fetches write until a file is whole; emptied when the store opens.
    public nonisolated var partialFolder: URL {
        directory.appending(path: "partial", directoryHint: .isDirectory)
    }
    public private(set) var limit: Int64
    private var manifest: AudioManifest
    /// The tracks served most recently, newest last: the one playing and the one loaded after it.
    private var recent: [String] = []
    private let now: @Sendable () -> Date

    /// The tracks served last that eviction leaves alone: the one playing, the one after it, and
    /// the one before for a skip back.
    static let protectedCount = 3

    /// Version 1 is the first (#128); version 2 adds `downloads` (#23). Add a step for every
    /// bump; never remove one.
    static let format = LibraryFileFormat(
        version: 2,
        migrations: [
            LibraryMigration(version: 1) { json in
                var json = json
                json["downloads"] = [String: Any]()
                return json
            }
        ])

    /// Where a download fetched in the background lands when the app wasn't running to take it
    /// (#23): `<key>.<ext>`, adopted by `adoptInbox()` when a download wants it.
    public nonisolated var inboxFolder: URL {
        directory.appending(path: "inbox", directoryHint: .isDirectory)
    }

    /// Opens, or creates, the store in `directory`.
    public init(
        directory: URL, limit: Int64, now: @escaping @Sendable () -> Date = Date.init
    ) throws {
        self.directory = directory
        self.limit = limit
        self.now = now
        try FileManager.default.createDirectory(
            at: directory.appending(path: "files", directoryHint: .isDirectory),
            withIntermediateDirectories: true)
        manifest =
            try Self.format.read(AudioManifest.self, at: directory.appending(path: "manifest.json"))
            ?? AudioManifest()
        Self.removeStrays(in: directory, keeping: Set(manifest.entries.values.map(\.file)))
        try FileManager.default.createDirectory(
            at: directory.appending(path: "inbox", directoryHint: .isDirectory),
            withIntermediateDirectories: true)
        try? FileManager.default.removeItem(
            at: directory.appending(path: "partial", directoryHint: .isDirectory))
    }

    // MARK: Where it lives

    /// `Application Support/B-Sides/Audio`, excluded from backup: the music is on the server.
    /// Application Support rather than Caches, so the system never empties it behind the app's
    /// back and downloads (#23) can live here too.
    public static func defaultRoot() throws -> URL {
        var root = try StorageLocation.applicationSupport()
            .appending(path: "B-Sides/Audio", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? root.setResourceValues(values)
        return root
    }

    /// The folder for one server, by its machine identifier, or `demo`.
    public static func directory(in root: URL, server: String) -> URL {
        let safe = String(server.map { $0.isLetter || $0.isNumber || $0 == "-" ? $0 : "_" })
        return root.appending(path: safe.isEmpty ? "_" : safe, directoryHint: .isDirectory)
    }

    // MARK: Reading

    /// The file for `key`, when the store has it and it's still there; a lost file is forgotten.
    public func file(for key: String) -> URL? {
        guard let entry = manifest.entries[key] else { return nil }
        let url = directory.appending(path: entry.file)
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else {
            manifest.entries[key] = nil
            try? save()
            return nil
        }
        return url
    }

    public func entry(for key: String) -> AudioEntry? {
        manifest.entries[key]
    }

    public func contains(_ key: String) -> Bool {
        manifest.entries[key] != nil
    }

    /// The bytes on disk, downloads included.
    public var usage: Int64 {
        manifest.entries.values.reduce(0) { $0 + $1.bytes }
    }

    /// The bytes of downloaded albums' tracks, which the limit doesn't count (#23).
    public var downloadUsage: Int64 {
        let pinned = pinned
        return manifest.entries.values.filter { pinned.contains($0.track.ratingKey) }
            .reduce(0) { $0 + $1.bytes }
    }

    /// The bytes the limit counts: what played and what was fetched ahead.
    public var cacheUsage: Int64 { usage - downloadUsage }

    /// The downloaded albums, newest first.
    public var downloads: [DownloadedAlbum] {
        manifest.downloads.values.sorted { ($0.added, $0.albumID) > ($1.added, $1.albumID) }
    }

    public func download(album id: String) -> DownloadedAlbum? {
        manifest.downloads[id]
    }

    /// A download's tracks not on disk yet.
    public func missing(album id: String) -> [StoredTrack] {
        manifest.downloads[id]?.tracks.filter { manifest.entries[$0.ratingKey] == nil } ?? []
    }

    /// The bytes on disk of an album's tracks.
    public func bytes(album id: String) -> Int64 {
        manifest.entries.values.filter { $0.track.albumID == id }.reduce(0) { $0 + $1.bytes }
    }

    /// The rating keys of every downloaded track, which eviction never touches.
    private var pinned: Set<String> {
        Set(manifest.downloads.values.flatMap { $0.tracks.map(\.ratingKey) })
    }

    /// How many tracks of each album are on disk, by album rating key.
    public var albums: [String: Int] {
        var counts: [String: Int] = [:]
        for entry in manifest.entries.values {
            guard let album = entry.track.albumID else { continue }
            counts[album, default: 0] += 1
        }
        return counts
    }

    /// An album's tracks on disk, in its order.
    public func tracks(album id: String) -> [StoredTrack] {
        manifest.entries.values
            .map(\.track)
            .filter { $0.albumID == id }
            .sorted { ($0.trackNumber ?? .max, $0.ratingKey) < ($1.trackNumber ?? .max, $1.ratingKey) }
    }

    // MARK: Writing

    /// Records that `key` is being played, so it's the last to go.
    public func touch(_ key: String) {
        recent.removeAll { $0 == key }
        recent.append(key)
        if recent.count > Self.protectedCount { recent.removeFirst(recent.count - Self.protectedCount) }
        guard manifest.entries[key] != nil else { return }
        manifest.entries[key]?.lastUsed = now()
        try? save()
    }

    /// Moves the finished file at `source` into the store as `track`'s, then evicts down to the
    /// limit. `fileExtension` is the stream's, such as `flac`, so AVFoundation knows the file.
    @discardableResult
    public func add(_ track: StoredTrack, from source: URL, fileExtension: String) throws -> AudioEntry {
        let ext = fileExtension.isEmpty ? "audio" : fileExtension.lowercased()
        let name = "files/\(Self.safeName(track.ratingKey)).\(ext)"
        let destination = directory.appending(path: name)
        let old = manifest.entries[track.ratingKey]
        if let old, old.file != name {
            try? FileManager.default.removeItem(at: directory.appending(path: old.file))
        }
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.moveItem(at: source, to: destination)
        let size = (try? destination.resourceValues(forKeys: [.fileSizeKey]).fileSize).flatMap { $0 } ?? 0
        let date = now()
        let entry = AudioEntry(
            track: track, file: name, bytes: Int64(size), added: old?.added ?? date, lastUsed: date)
        manifest.entries[track.ratingKey] = entry
        evict()
        try save()
        return entry
    }

    /// Sets the limit and evicts down to it.
    public func setLimit(_ bytes: Int64) throws {
        limit = bytes
        evict()
        try save()
    }

    /// Removes every file but the downloads and the ones that may be playing.
    public func removeAll() throws {
        let keep = Set(recent).union(pinned)
        for (key, entry) in manifest.entries where !keep.contains(key) {
            try? FileManager.default.removeItem(at: directory.appending(path: entry.file))
            manifest.entries[key] = nil
        }
        try save()
    }

    // MARK: Downloads

    /// Marks `album` downloaded: its tracks on disk are never evicted, and the ones missing are
    /// for the downloader to fetch (#23). Downloading it again updates its track list.
    public func addDownload(_ album: DownloadedAlbum) throws {
        var album = album
        if let old = manifest.downloads[album.albumID] { album.added = old.added }
        manifest.downloads[album.albumID] = album
        try save()
    }

    /// Removes a download, and with it its tracks' files, but the ones that may be playing,
    /// which stay as cache.
    public func removeDownload(album id: String) throws {
        guard let album = manifest.downloads.removeValue(forKey: id) else { return }
        let keep = Set(recent).union(pinned)
        for track in album.tracks where !keep.contains(track.ratingKey) {
            guard let entry = manifest.entries.removeValue(forKey: track.ratingKey) else { continue }
            try? FileManager.default.removeItem(at: directory.appending(path: entry.file))
        }
        evict()
        try save()
    }

    /// Takes in the files a background download left in `inboxFolder` while the app wasn't
    /// running, for the downloads that want them; anything else there is removed.
    public func adoptInbox() {
        let names = (try? FileManager.default.contentsOfDirectory(
            atPath: inboxFolder.path(percentEncoded: false))) ?? []
        var wanted: [String: StoredTrack] = [:]
        for album in manifest.downloads.values {
            for track in album.tracks where manifest.entries[track.ratingKey] == nil {
                wanted[Self.safeName(track.ratingKey)] = track
            }
        }
        for name in names {
            let url = inboxFolder.appending(path: name)
            let base = (name as NSString).deletingPathExtension
            if let track = wanted[base] {
                _ = try? add(track, from: url, fileExtension: (name as NSString).pathExtension)
            } else {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    // MARK: Helpers

    private func evict() {
        let gone = AudioCachePolicy.evictions(
            Array(manifest.entries.values), limit: limit, protected: Set(recent), pinned: pinned)
        for key in gone {
            guard let entry = manifest.entries.removeValue(forKey: key) else { continue }
            try? FileManager.default.removeItem(at: directory.appending(path: entry.file))
        }
    }

    private func save() throws {
        try Self.format.write(manifest, to: directory.appending(path: "manifest.json"))
    }

    /// A rating key as a file name: Plex's are digits, but nothing here relies on that.
    static func safeName(_ key: String) -> String {
        let safe = String(key.map { $0.isLetter || $0.isNumber || $0 == "-" ? $0 : "_" })
        return safe.isEmpty ? "_" : safe
    }

    /// Removes files in `files/` the manifest doesn't list, such as one moved in just before a
    /// crash, so they can't fill the disk unseen.
    private static func removeStrays(in directory: URL, keeping known: Set<String>) {
        let folder = directory.appending(path: "files", directoryHint: .isDirectory)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? []
        for name in names where !known.contains("files/" + name) {
            try? FileManager.default.removeItem(at: folder.appending(path: name))
        }
    }
}

/// Which files go when the store is over its limit (#128).
public enum AudioCachePolicy {
    /// The rating keys to remove, least recently used first, until what's left fits in `limit`.
    /// `protected` keys stay even when the store is still over the limit: they may be playing.
    /// `pinned` keys, the downloads' (#23), neither count toward the limit nor ever go.
    public static func evictions(
        _ entries: [AudioEntry], limit: Int64, protected: Set<String>, pinned: Set<String> = []
    ) -> [String] {
        let entries = entries.filter { !pinned.contains($0.track.ratingKey) }
        var total = entries.reduce(0) { $0 + $1.bytes }
        guard total > limit else { return [] }
        var gone: [String] = []
        let oldestFirst = entries.sorted {
            ($0.lastUsed, $0.track.ratingKey) < ($1.lastUsed, $1.track.ratingKey)
        }
        for entry in oldestFirst where total > limit {
            guard !protected.contains(entry.track.ratingKey) else { continue }
            gone.append(entry.track.ratingKey)
            total -= entry.bytes
        }
        return gone
    }
}
