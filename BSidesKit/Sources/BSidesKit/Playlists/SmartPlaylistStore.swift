import Foundation

/// Where the smart playlists are saved (#127): `Application Support/Playlists/smart-playlists.json`
/// (or the isolated run's copy, `StorageLocation`), as `{"schemaVersion": 1, "playlists": […]}`.
///
/// - **User data, so it is backed up** (unlike the library cache, which the server can refill),
///   and it isn't tied to a server: a rule names fields, not rating keys, so the same playlists
///   work on every library, the demo's too. Sign-out leaves them.
/// - **Versioned like the cache** (`LibraryFileFormat`): an older file migrates step by step and
///   keeps a `.v<n>.json` copy; a file that doesn't parse is moved aside as `.unreadable.json`,
///   never deleted; one from a newer build throws `LibraryStoreError.newerSchema` and is left
///   alone, and the store then refuses to save over it.
public final class SmartPlaylistStore: Sendable {
    public let file: URL?
    private let format: LibraryFileFormat

    /// Version 1 is the first (#127). Bump it only with a step in `migrations`; never remove one.
    static let currentFormat = LibraryFileFormat(version: 1, migrations: [])

    public init(file: URL?) {
        self.file = file
        format = Self.currentFormat
    }

    init(file: URL?, format: LibraryFileFormat) {
        self.file = file
        self.format = format
    }

    /// The app's own file, in Application Support.
    public static func standard() throws -> SmartPlaylistStore {
        let folder = try StorageLocation.applicationSupport()
            .appending(path: "Playlists", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return SmartPlaylistStore(file: folder.appending(path: "smart-playlists.json"))
    }

    /// The saved playlists; none when nothing was saved yet.
    public func load() throws -> [SmartPlaylist] {
        guard let file else { return [] }
        guard let saved = try format.read(SmartPlaylistFile.self, at: file) else { return [] }
        if saved.unreadable > 0 {
            // Keep the whole file before the next save drops what couldn't be read.
            let copy = file.deletingPathExtension().appendingPathExtension("partly-unreadable")
                .appendingPathExtension("json")
            try? FileManager.default.removeItem(at: copy)
            try? FileManager.default.copyItem(at: file, to: copy)
        }
        return saved.playlists
    }

    /// Saves the playlists atomically.
    public func save(_ playlists: [SmartPlaylist]) throws {
        guard let file else { return }
        try format.write(SmartPlaylistFile(playlists: playlists), to: file)
    }
}

/// The file's payload, beside `schemaVersion`.
struct SmartPlaylistFile: Codable, Sendable {
    var playlists: [SmartPlaylist]
    /// How many saved playlists didn't decode; not saved.
    var unreadable = 0

    init(playlists: [SmartPlaylist]) {
        self.playlists = playlists
    }

    func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(playlists, forKey: .playlists)
    }

    enum CodingKeys: String, CodingKey { case playlists }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        // A playlist that doesn't decode is left out, not the whole file; `load()` keeps a copy
        // of the file first. Rare by design: every field decodes leniently.
        let all = (try? values.decodeIfPresent([Lenient<SmartPlaylist>].self, forKey: .playlists)) ?? []
        playlists = all.compactMap(\.value)
        unreadable = all.count - playlists.count
    }
}
