import BSidesKit
import Foundation
import os

/// The app's playlists (#127): the user's smart playlists, saved on the device, and the open
/// server's own playlists, read and never written (AGENTS.md → Ground rules).
///
/// - **Smart playlists** load once from `SmartPlaylistStore` and save on every change. A file from
///   a newer build is left alone, and changes then aren't saved (`canSave`).
/// - **The library** they evaluate against is prepared once per shelf (`SmartLibrary`), off the
///   main actor, with the tracks the library cache holds; tracks listed later for playing join
///   it, so the rules on tracks see more as the user plays.
/// - **Plex playlists** are asked of the server once per library.
@MainActor
@Observable
final class PlaylistLibrary {
    private(set) var smart: [SmartPlaylist] = []
    /// `false` when the saved file came from a newer build, or couldn't be opened.
    private(set) var canSave = true
    private(set) var plex: [PlexPlaylist] = []
    /// The library the smart playlists evaluate against; `nil` while it's being prepared.
    private(set) var library: SmartLibrary?
    /// Counts changes to `library`, so views evaluate again when it changes.
    private(set) var libraryVersion = 0

    @ObservationIgnored private let store: SmartPlaylistStore?
    @ObservationIgnored private var plexGeneration: Int?
    @ObservationIgnored private var preparing: Task<Void, Never>?
    @ObservationIgnored private var listed: [String: [Track]] = [:]

    private static let logger = Logger(subsystem: "com.silachev.bsides", category: "playlists")

    /// The app's one, made on first use, after launch has chosen where files live
    /// (`StorageLocation`): a view's `@State` initial value runs on every rebuild of the view, so
    /// it must not open the file each time.
    static let shared = PlaylistLibrary()

    init(store: SmartPlaylistStore? = try? SmartPlaylistStore.standard()) {
        self.store = store
        // Nowhere to save: say so, rather than lose what the user makes.
        canSave = store != nil
        do {
            smart = try store?.load() ?? []
        } catch {
            canSave = false
            Self.logger.error("Couldn't open the smart playlists: \(String(describing: error), privacy: .public)")
        }
    }

    // MARK: Smart playlists

    func playlist(_ id: SmartPlaylist.ID) -> SmartPlaylist? {
        smart.first { $0.id == id }
    }

    /// Adds a new playlist, or replaces the one with its id.
    func save(_ playlist: SmartPlaylist) {
        var playlist = playlist
        playlist.updatedAt = Date()
        if let index = smart.firstIndex(where: { $0.id == playlist.id }) {
            smart[index] = playlist
        } else {
            smart.append(playlist)
        }
        persist()
    }

    func rename(_ id: SmartPlaylist.ID, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, var playlist = playlist(id) else { return }
        playlist.name = name
        save(playlist)
    }

    func delete(_ id: SmartPlaylist.ID) {
        smart.removeAll { $0.id == id }
        persist()
    }

    private func persist() {
        guard canSave else { return }
        do {
            try store?.save(smart)
        } catch {
            Self.logger.error("Couldn't save the smart playlists: \(String(describing: error), privacy: .public)")
        }
    }

    // MARK: The library

    /// Prepares the shelf's albums, and the tracks the cache holds, for evaluating. A new shelf
    /// (a refresh, another library) prepares again; the tracks listed so far stay while the
    /// library is the same one.
    func follow(_ loaded: LoadedLibrary, model: ConnectModel) {
        preparing?.cancel()
        let albums = loaded.albums
        // Rating keys belong to a server, so tracks listed on one never carry over to another.
        let key = loaded.isDemo
            ? "demo"
            : (model.choice.map { $0.serverID + "/" + $0.sections.map(\.key).joined(separator: ",") } ?? "")
        if key != libraryKey { listed = [:] }
        libraryKey = key
        let listed = listed
        preparing = Task {
            let cached = await model.cachedTracksByAlbum()
            let prepared = await Task.detached(priority: .userInitiated) {
                SmartLibrary(albums: albums, tracks: cached.merging(listed) { _, new in new })
            }.value
            guard !Task.isCancelled else { return }
            library = prepared
            libraryVersion += 1
            #if DEBUG
                Self.logger.notice(
                    "Smart playlists: library of \(prepared.albumCount) albums, \(prepared.tracks.count) with tracks known")
            #endif
        }
    }

    /// The server and sections the tracks in `listed` belong to.
    @ObservationIgnored private var libraryKey: String?

    /// Keeps tracks listed for playing, so the rules on tracks see them from now on.
    func remember(_ tracks: [String: [Track]]) {
        guard !tracks.isEmpty, let library else { return }
        listed.merge(tracks) { _, new in new }
        self.library = library.adding(tracks: tracks)
        libraryVersion += 1
    }

    // MARK: Plex playlists

    /// The server's playlists, asked once per library; none when it can't be reached.
    func loadPlex(model: ConnectModel) async {
        let generation = model.libraryGeneration
        guard plexGeneration != generation, let server = model.library else { return }
        do {
            let found = try await server.playlists()
            // A newer library's answer wins over an older one that came back late.
            guard model.libraryGeneration == generation else { return }
            plex = found
            plexGeneration = generation
        } catch {
            // Not marked as loaded, so the next change (a refresh reaching the server) asks again.
            guard model.libraryGeneration == generation else { return }
            plex = []
            Self.logger.error("Couldn't list Plex playlists: \(PlexToken.redacting("\(error)"), privacy: .public)")
        }
        #if DEBUG
            Self.logger.notice("Plex playlists: \(self.plex.count)")
        #endif
    }
}
