import BSidesKit
import Foundation
import Synchronization

/// A Plex server the tests can change, break and count calls on (#7). Its library is generated
/// in memory: made-up names only (AGENTS.md → Ground rules).
final class FakePlexLibrary: PlexLibrary {
    static let section = "1"

    struct State {
        var artists: [PlexArtist] = []
        var albums: [PlexAlbum] = []
        var tracks: [String: [PlexTrack]] = [:]
        /// Every call fails once this many calls have succeeded; `nil` never.
        var failAfter: Int?
        var calls = 0
        /// Each call, as `name start` or `name since start`.
        var log: [String] = []
    }

    let state: Mutex<State>

    init(artists: [PlexArtist] = [], albums: [PlexAlbum] = []) {
        state = Mutex(State(artists: artists, albums: albums))
    }

    /// A library of `albumCount` albums by `artistCount` artists, updated at 1000, 1001, …
    static func generated(albums albumCount: Int, artists artistCount: Int) -> FakePlexLibrary {
        let artists = (0..<artistCount).map { index in
            PlexArtist(
                ratingKey: "ar\(index)", title: "Made-up Artist \(index)", addedAt: 1000 + index,
                updatedAt: 1000 + index)
        }
        let albums = (0..<albumCount).map { index in
            let artist = artists[index % artistCount]
            return PlexAlbum(
                ratingKey: "al\(index)", title: "Invented Album \(index)",
                parentRatingKey: artist.ratingKey, parentTitle: artist.title,
                year: index % 7 == 0 ? nil : 1960 + index % 60, leafCount: 1,
                viewCount: index % 13, addedAt: 1000 + index, updatedAt: 1000 + index)
        }
        return FakePlexLibrary(artists: artists, albums: albums)
    }

    func change(_ body: (inout State) -> Void) {
        state.withLock { body(&$0) }
    }

    var log: [String] { state.withLock { $0.log } }

    /// Counts a call and fails it if the server is "down".
    private func call(_ entry: String) throws -> State {
        try state.withLock { state in
            if let failAfter = state.failAfter, state.calls >= failAfter {
                throw URLError(.notConnectedToInternet)
            }
            state.calls += 1
            state.log.append(entry)
            return state
        }
    }

    private func page<Item>(_ items: [Item], start: Int, size: Int) -> PlexPage<Item> {
        let lower = min(max(start, 0), items.count)
        let upper = lower + min(size, items.count - lower)
        return PlexPage(items: Array(items[lower..<upper]), offset: lower, totalSize: items.count)
    }

    func sections() async throws -> [PlexSection] { [] }

    func artists(section: String, start: Int, size: Int) async throws -> PlexPage<PlexArtist> {
        page(try call("artists \(start)").artists, start: start, size: size)
    }

    func albums(section: String, start: Int, size: Int) async throws -> PlexPage<PlexAlbum> {
        page(try call("albums \(start)").albums, start: start, size: size)
    }

    func artists(
        section: String, updatedSince: Int, start: Int, size: Int
    ) async throws -> PlexPage<PlexArtist> {
        let artists = try call("artists since \(updatedSince) \(start)").artists
        return page(artists.filter { ($0.updatedAt ?? 0) >= updatedSince }, start: start, size: size)
    }

    func albums(
        section: String, updatedSince: Int, start: Int, size: Int
    ) async throws -> PlexPage<PlexAlbum> {
        let albums = try call("albums since \(updatedSince) \(start)").albums
        return page(albums.filter { ($0.updatedAt ?? 0) >= updatedSince }, start: start, size: size)
    }

    func ratingKeys(section: String, kind: PlexItemKind) async throws -> [String] {
        let state = try call("keys \(kind)")
        return kind == .album ? state.albums.map(\.ratingKey) : state.artists.map(\.ratingKey)
    }

    func artists(section: String, ratingKeys: [String]) async throws -> [PlexArtist] {
        let wanted = Set(ratingKeys)
        return try call("artists by key").artists.filter { wanted.contains($0.ratingKey) }
    }

    func albums(section: String, ratingKeys: [String]) async throws -> [PlexAlbum] {
        let wanted = Set(ratingKeys)
        return try call("albums by key").albums.filter { wanted.contains($0.ratingKey) }
    }

    func tracks(album ratingKey: String) async throws -> [PlexTrack] {
        guard let tracks = try call("tracks \(ratingKey)").tracks[ratingKey] else {
            throw PlexError.notFound("/library/metadata/\(ratingKey)/children")
        }
        return tracks
    }

    func tracks(ratingKeys: [String]) async throws -> [PlexTrack] {
        let wanted = Set(ratingKeys)
        return try call("tracks by key \(ratingKeys.joined(separator: ","))").tracks.values
            .flatMap(\.self).filter { wanted.contains($0.ratingKey) }
    }

    func cover(_ thumb: String, size: Int) async throws -> Data {
        _ = try call("cover")
        throw PlexError.notFound(thumb)
    }
}

/// A server that can't be reached: every call fails, and counts.
final class OfflinePlexLibrary: PlexLibrary {
    let calls = Mutex(0)

    private func fail() throws -> Never {
        calls.withLock { $0 += 1 }
        throw URLError(.notConnectedToInternet)
    }

    func sections() async throws -> [PlexSection] { try fail() }
    func artists(section: String, start: Int, size: Int) async throws -> PlexPage<PlexArtist> { try fail() }
    func albums(section: String, start: Int, size: Int) async throws -> PlexPage<PlexAlbum> { try fail() }
    func tracks(album ratingKey: String) async throws -> [PlexTrack] { try fail() }
    func tracks(ratingKeys: [String]) async throws -> [PlexTrack] { try fail() }
    func cover(_ thumb: String, size: Int) async throws -> Data { try fail() }
}

/// A fresh folder for one test's cache, removed when the test ends.
struct TemporaryDirectory: ~Copyable {
    let url = FileManager.default.temporaryDirectory
        .appending(path: "BSidesKitTests-\(UUID().uuidString)", directoryHint: .isDirectory)

    deinit { try? FileManager.default.removeItem(at: url) }
}
