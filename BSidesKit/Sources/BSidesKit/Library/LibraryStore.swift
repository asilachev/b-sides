import Foundation

/// The library cache on the device (#7): one music section's artists and albums, and the tracks
/// of the albums opened so far.
///
/// Opening a store reads its files and never touches the network, so the shelf opens from the
/// cache straight away; `LibrarySync` fills and refreshes it from Plex.
///
/// **On disk**, in its own folder (by default in Application Support, excluded from backups since
/// the server has it all):
/// - `library.json`: `{"schemaVersion": n, "snapshot": …}`, the artists and albums;
/// - `tracks/<album>.json`: `{"schemaVersion": n, "albumUpdatedAt": …, "tracks": […]}`, one per
///   album, so opening an album doesn't rewrite the whole library;
/// - `details/<key>.json`: `{"schemaVersion": n, "details": …}`, one per artist or album: its
///   summary, tags and similar artists (`LibraryDetails`, #126), kept out of `library.json` so
///   the long texts don't slow every save.
///
/// **The cache survives every update** (AGENTS.md → Ground rules). Each file carries a schema
/// version. A file from an older version is migrated step by step, a copy of the original is kept
/// as `<name>.v<n>.json`, and the migrated file is saved; it is never wiped (only sign-out
/// removes it, through `removeAll()`, because the user asked). Every field added
/// later decodes as empty from an older file, so adding a field needs no new version: bump the
/// version, and add a step to `LibraryFileFormat.migrations`, only when a field changes meaning or
/// shape. A file that doesn't parse is moved aside as `<name>.unreadable.json`, not deleted.
public actor LibraryStore {
    /// The folder the files live in; `nil` for a store kept only in memory.
    public nonisolated let directory: URL?
    /// The artists and albums.
    public private(set) var snapshot: LibrarySnapshot

    private let format: LibraryFileFormat
    private var tracksByAlbum: [String: TrackFile] = [:]
    /// Details read or stored so far, by rating key (#126).
    private var detailsByItem: [String: LibraryDetails] = [:]
    private var isDirty = false
    /// Set by `removeAll()`: a sync still running then can't write the library back.
    private var isRemoved = false

    /// Opens the cache in `directory`, creating it if needed. Reads from disk only.
    ///
    /// - Throws: `LibraryStoreError.newerSchema` when a newer version of the app wrote the cache;
    ///   the files are left untouched for that version.
    public init(directory: URL) throws {
        try self.init(directory: directory, format: .current)
    }

    /// A store that keeps everything in memory, for previews and tests.
    public init() {
        directory = nil
        format = .current
        snapshot = LibrarySnapshot()
    }

    init(directory: URL, format: LibraryFileFormat) throws {
        self.directory = directory
        self.format = format
        try FileManager.default.createDirectory(
            at: directory.appending(path: "tracks"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(
            at: directory.appending(path: "details"), withIntermediateDirectories: true)
        // The server holds the library, so backing up the cache would only cost the user space.
        var folder = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)

        let decoded = try format.read(
            LibraryFile.self, at: directory.appending(path: "library.json"))
        snapshot = decoded?.snapshot ?? LibrarySnapshot()
    }

    /// The folder that holds every section's cache, in Application Support.
    public static func defaultRoot() throws -> URL {
        try StorageLocation.applicationSupport().appending(path: "Library", directoryHint: .isDirectory)
    }

    /// The default folder for one music section of one server, inside `defaultRoot()`.
    public static func defaultDirectory(server: String, section: String) throws -> URL {
        directory(in: try defaultRoot(), server: server, section: section)
    }

    /// The folder for one music section of one server inside `root`, which tests point at a
    /// temporary folder.
    public static func directory(in root: URL, server: String, section: String) -> URL {
        root.appending(path: Self.fileName(server) + "-" + Self.fileName(section))
    }

    // MARK: Sign-out

    /// Removes this cache from memory and disk, for sign-out: "Sign out removes the token and the
    /// cached library" (docs/plan.md → #5). The one time the cache is wiped, because the user
    /// asked. The store stays empty afterwards, even if a sync is still running.
    ///
    /// The app wires it to `PlexAccount.onSignOut`, with `removeEveryCache()` for the sections
    /// that aren't open:
    ///
    /// ```swift
    /// await account.onSignOut {
    ///     try? await store.removeAll()
    ///     try? LibraryStore.removeEveryCache()
    /// }
    /// ```
    public func removeAll() throws {
        isRemoved = true
        isDirty = false
        snapshot = LibrarySnapshot()
        tracksByAlbum = [:]
        detailsByItem = [:]
        if let directory, FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
    }

    /// Removes every section's cache under `root` (by default `defaultRoot()`), for sign-out.
    public static func removeEveryCache(root: URL? = nil) throws {
        let root = try root ?? defaultRoot()
        if FileManager.default.fileExists(atPath: root.path) {
            try FileManager.default.removeItem(at: root)
        }
    }

    // MARK: Reading

    /// The albums in a shelf order.
    public func albums(sortedBy order: AlbumOrder) -> [Album] {
        snapshot.albums(sortedBy: order)
    }

    /// The tracks cached for an album, in disc and track order, or `nil` when none are.
    ///
    /// - Parameter allowStale: whether to return tracks cached before the album last changed on
    ///   the server, as when the server can't be reached.
    public func cachedTracks(album id: String, allowStale: Bool = false) -> [Track]? {
        guard let file = trackFile(album: id) else { return nil }
        if !allowStale, file.albumUpdatedAt != snapshot.albums[id]?.updatedAt { return nil }
        return file.tracks
    }

    /// The details cached for an artist or an album, current or not, or `nil` when none are
    /// (#126). Reads the disk only; `hasCurrentDetails(_:)` says whether they're stale.
    public func cachedDetails(_ id: String) -> LibraryDetails? {
        if let details = detailsByItem[id] { return details }
        guard let url = detailsURL(id), let file = try? format.read(DetailsFile.self, at: url)
        else { return nil }
        detailsByItem[id] = file.details
        return file.details
    }

    /// Whether the cached details of `id` are as new as the artist or album: details fetched
    /// before it last changed on the server are fetched again.
    public func hasCurrentDetails(_ id: String) -> Bool {
        if let artist = snapshot.artists[id] { return !artist.needsDetails }
        if let album = snapshot.albums[id] { return !album.needsDetails }
        return cachedDetails(id) != nil
    }

    /// The artists and the albums whose details are missing or stale, artists first, each A–Z
    /// by rating key so a fill that stops picks up where it was.
    func itemsNeedingDetails() -> (artists: [String], albums: [String]) {
        (
            snapshot.artists.values.filter(\.needsDetails).map(\.id).sorted(),
            snapshot.albums.values.filter(\.needsDetails).map(\.id).sorted()
        )
    }

    /// Every album's cached tracks, by album rating key, for the rules on tracks of smart
    /// playlists (#127). Reads each `tracks/<album>.json` not read yet. Only tracks cached since
    /// the album last changed count: older ones may name files the server no longer has, so their
    /// albums are listed again instead.
    public func allCachedTracks() -> [String: [Track]] {
        if let directory,
            let names = try? FileManager.default.contentsOfDirectory(atPath: directory.appending(path: "tracks").path)
        {
            for name in names where name.hasSuffix(".json") && name.split(separator: ".").count == 2 {
                let id = String(name.dropLast(5)).removingPercentEncoding ?? String(name.dropLast(5))
                _ = trackFile(album: id)
            }
        }
        return tracksByAlbum.filter { id, file in
            guard let album = snapshot.albums[id] else { return false }
            return file.albumUpdatedAt == album.updatedAt
        }.mapValues(\.tracks)
    }

    // MARK: Changing (LibrarySync)

    /// Artists from a list, keeping the tags their cached details found (#126).
    func upsert(artists: [Artist]) {
        guard !isRemoved else { return }
        for artist in artists {
            snapshot.artists[artist.id] = artist.keepingDetails(of: snapshot.artists[artist.id])
        }
        isDirty = isDirty || !artists.isEmpty
    }

    /// Albums from a list, keeping the tags their cached details found (#126).
    func upsert(albums: [Album]) {
        guard !isRemoved else { return }
        for album in albums {
            snapshot.albums[album.id] = album.keepingDetails(of: snapshot.albums[album.id])
        }
        isDirty = isDirty || !albums.isEmpty
    }

    /// Caches details, each in its own file straight away, and puts their tags on the artist or
    /// album, which `save()` writes (#126).
    ///
    /// - Returns: how many artists and albums the details gave other tags than they had, so the
    ///   shelf shows the library again only when grouping would change.
    @discardableResult
    func storeDetails(_ details: [LibraryDetails]) throws -> Int {
        guard !isRemoved else { return 0 }
        var retagged = 0
        for item in details {
            detailsByItem[item.id] = item
            if let url = detailsURL(item.id) { try format.write(DetailsFile(details: item), to: url) }
            switch item.kind {
            case .artist:
                if let artist = snapshot.artists[item.id] {
                    let applied = artist.applying(item)
                    if (applied.genres, applied.styles, applied.moods, applied.countries)
                        != (artist.genres, artist.styles, artist.moods, artist.countries)
                    {
                        retagged += 1
                    }
                    snapshot.artists[item.id] = applied
                }
            case .album:
                if let album = snapshot.albums[item.id] {
                    let applied = album.applying(item)
                    if (applied.genres, applied.styles, applied.moods, applied.collections)
                        != (album.genres, album.styles, album.moods, album.collections)
                    {
                        retagged += 1
                    }
                    snapshot.albums[item.id] = applied
                }
            }
        }
        isDirty = isDirty || !details.isEmpty
        return retagged
    }

    func removeArtists(_ ids: some Collection<String>) {
        for id in ids {
            snapshot.artists[id] = nil
            removeDetails(id)
        }
        isDirty = isDirty || !ids.isEmpty
    }

    /// Removes albums the server no longer has, with their cached tracks and details.
    func removeAlbums(_ ids: some Collection<String>) throws {
        for id in ids {
            snapshot.albums[id] = nil
            tracksByAlbum[id] = nil
            if let url = trackURL(album: id), FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.removeItem(at: url)
            }
            removeDetails(id)
        }
        isDirty = isDirty || !ids.isEmpty
    }

    /// The server removed the item, so its details go with it; a file that won't go is harmless.
    private func removeDetails(_ id: String) {
        detailsByItem[id] = nil
        if let url = detailsURL(id), FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    func setCheckpoint(_ checkpoint: LoadCheckpoint?) {
        guard !isRemoved else { return }
        snapshot.checkpoint = checkpoint
        isDirty = true
    }

    func markSynced(at date: Date) {
        guard !isRemoved else { return }
        // Whole seconds, like Plex's times, so the value reads back from JSON exactly.
        snapshot.syncedAt = Date(plexTime: date.plexTime)
        isDirty = true
    }

    /// Caches an album's tracks and saves them straight away, in their own file.
    func storeTracks(_ tracks: [Track], album id: String) throws {
        guard !isRemoved else { return }
        let file = TrackFile(albumUpdatedAt: snapshot.albums[id]?.updatedAt, tracks: tracks)
        tracksByAlbum[id] = file
        if let url = trackURL(album: id) { try format.write(file, to: url) }
    }

    /// Writes the artists and albums to disk if they changed since the last save.
    public func save() throws {
        guard isDirty, !isRemoved else { return }
        if let directory {
            try format.write(LibraryFile(snapshot: snapshot), to: directory.appending(path: "library.json"))
        }
        isDirty = false
    }

    // MARK: Files

    private func trackFile(album id: String) -> TrackFile? {
        if let file = tracksByAlbum[id] { return file }
        guard let url = trackURL(album: id),
            let file = try? format.read(TrackFile.self, at: url)
        else { return nil }
        tracksByAlbum[id] = file
        return file
    }

    private func trackURL(album id: String) -> URL? {
        directory?.appending(path: "tracks").appending(path: Self.fileName(id) + ".json")
    }

    private func detailsURL(_ id: String) -> URL? {
        directory?.appending(path: "details").appending(path: Self.fileName(id) + ".json")
    }

    /// A rating key or server id as a file name. Rating keys are opaque strings, so anything but
    /// letters and digits is percent-encoded.
    private static func fileName(_ key: String) -> String {
        key.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? key
    }
}

/// What can stop the cache from opening.
public enum LibraryStoreError: Error, Equatable, Sendable {
    /// A newer version of the app wrote the cache. It is left as it is, for that version.
    case newerSchema(found: Int, supported: Int)
}

/// `library.json`'s payload.
struct LibraryFile: Codable, Sendable {
    var snapshot: LibrarySnapshot
}

/// `tracks/<album>.json`'s payload. `albumUpdatedAt` is the album's `updatedAt` when the tracks
/// were fetched: once the album changes on the server, they are fetched again.
struct TrackFile: Codable, Sendable {
    var albumUpdatedAt: Date?
    var tracks: [Track]
}

/// `details/<key>.json`'s payload (#126).
struct DetailsFile: Codable, Sendable {
    var details: LibraryDetails
}

/// One step that brings a file's JSON from `version` to `version + 1`.
struct LibraryMigration: Sendable {
    let version: Int
    let migrate: @Sendable (_ json: [String: Any]) throws -> [String: Any]
}

/// The schema version and the migrations of the cache's files.
struct LibraryFileFormat: Sendable {
    /// The version this build writes.
    let version: Int
    /// The steps from each older version, by the version they start from.
    let migrations: [LibraryMigration]

    /// Version 1 is the first (#7). Add a step here for every bump; never remove one.
    static let current = LibraryFileFormat(version: 3, migrations: [stylesArrive, detailsArrive])

    /// 1 → 2 (#107): albums gain their styles. A version 1 cache never asked for them, and a
    /// refresh asks only for albums changed since, so the step keeps every album as it is and
    /// asks for the albums to load again from the start: the next sync pages through them,
    /// filling in the styles while the shelf shows the cache as before. A load that stopped in
    /// the artists goes on as it was; one that stopped in the albums starts them again.
    static let stylesArrive = LibraryMigration(version: 1) { json in
        guard var snapshot = json["snapshot"] as? [String: Any] else { return json }
        let checkpoint = snapshot["checkpoint"] as? [String: Any]
        let hasAlbums = !((snapshot["albums"] as? [String: Any]) ?? [:]).isEmpty
        if checkpoint?["phase"] as? String == "artists" || (checkpoint == nil && !hasAlbums) {
            return json
        }
        snapshot["checkpoint"] = ["phase": "albums", "nextOffset": 0]
        var json = json
        json["snapshot"] = snapshot
        return json
    }

    /// 2 → 3 (#126): artists gain their genres, styles, moods and countries, albums their moods
    /// and collections, and both a `detailsUpdatedAt`; summaries arrive in `details/` files,
    /// which no older version wrote. As in `stylesArrive`, every record is kept as it is and the
    /// library loads again, this time from the artists, so the lists fill in the new tags while
    /// the shelf shows the cache; every item then has no details yet, so the background fill
    /// (`LibrarySync.fillDetails`) fetches them all once. A load that stopped in the artists
    /// goes on as it was. Track files have no snapshot and pass through unchanged.
    static let detailsArrive = LibraryMigration(version: 2) { json in
        guard var snapshot = json["snapshot"] as? [String: Any] else { return json }
        let checkpoint = snapshot["checkpoint"] as? [String: Any]
        let hasItems =
            !((snapshot["albums"] as? [String: Any]) ?? [:]).isEmpty
            || !((snapshot["artists"] as? [String: Any]) ?? [:]).isEmpty
        if checkpoint?["phase"] as? String == "artists" || (checkpoint == nil && !hasItems) {
            return json
        }
        snapshot["checkpoint"] = ["phase": "artists", "nextOffset": 0]
        var json = json
        json["snapshot"] = snapshot
        return json
    }

    /// Reads a file, migrating it if an older version wrote it; `nil` when there is none.
    func read<Payload: Codable & Sendable>(_ type: Payload.Type, at url: URL) throws -> Payload? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        guard var json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            try moveAside(url, as: "unreadable")
            return nil
        }
        // A file without a version predates versioning: version 0.
        let found = json["schemaVersion"] as? Int ?? 0
        if found > version {
            throw LibraryStoreError.newerSchema(found: found, supported: version)
        }
        if found < version {
            for step in found..<version {
                guard let migration = migrations.first(where: { $0.version == step }) else {
                    try moveAside(url, as: "unreadable")
                    return nil
                }
                json = try migration.migrate(json)
            }
            json["schemaVersion"] = version
        }
        do {
            let payload = try Self.decoder.decode(
                Envelope<Payload>.self, from: JSONSerialization.data(withJSONObject: json)
            ).payload
            if found < version {
                // Keep the original, then save the migrated file, so a bad step loses nothing.
                try copyAside(url, as: "v\(found)")
                try write(payload, to: url)
            }
            return payload
        } catch let error as LibraryStoreError {
            throw error
        } catch {
            try moveAside(url, as: "unreadable")
            return nil
        }
    }

    /// Writes a file atomically: a crash mid-write leaves the old file, not half a new one.
    func write<Payload: Codable & Sendable>(_ payload: Payload, to url: URL) throws {
        let data = try Self.encoder.encode(Envelope(schemaVersion: version, payload: payload))
        try data.write(to: url, options: .atomic)
    }

    private func moveAside(_ url: URL, as suffix: String) throws {
        let destination = asideURL(url, suffix)
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.moveItem(at: url, to: destination)
    }

    private func copyAside(_ url: URL, as suffix: String) throws {
        let destination = asideURL(url, suffix)
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.copyItem(at: url, to: destination)
    }

    private func asideURL(_ url: URL, _ suffix: String) -> URL {
        url.deletingPathExtension().appendingPathExtension(suffix).appendingPathExtension("json")
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return decoder
    }()
}

/// The schema version next to a file's payload. The payload's own keys sit beside
/// `schemaVersion`, so a file reads `{"schemaVersion": 1, "snapshot": …}`.
private struct Envelope<Payload: Codable & Sendable>: Codable, Sendable {
    var schemaVersion: Int
    var payload: Payload

    init(schemaVersion: Int, payload: Payload) {
        self.schemaVersion = schemaVersion
        self.payload = payload
    }

    enum CodingKeys: String, CodingKey { case schemaVersion }

    init(from decoder: any Decoder) throws {
        schemaVersion = try decoder.container(keyedBy: CodingKeys.self)
            .decode(Int.self, forKey: .schemaVersion)
        payload = try Payload(from: decoder)
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(schemaVersion, forKey: .schemaVersion)
        try payload.encode(to: encoder)
    }
}
