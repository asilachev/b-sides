import BSidesKit
import Foundation
import SwiftUI

/// The loaded library on the shelf (#13), its covers from the library the model connected to.
///
/// A shelf opened from the cache shows before the server answers; its covers keep their coloured
/// placeholders until the refresh behind it reaches the server.
struct LibraryShelf: View {
    let model: ConnectModel
    let library: LoadedLibrary
    @Environment(\.playback) private var playback
    @State private var covers = CoverStore(cache: CoverCache(library: UnreachableLibrary(), directory: nil))

    var body: some View {
        // In the order the user chose, remembered across launches (#14).
        SortedShelf(
            library: library.albums,
            covers: covers,
            position: BSidesApp.launchPosition,
            fling: BSidesApp.launchFling,
            onPlay: playback.map { playback in
                { album in Task { await playback.play(album: album.id, from: model) } }
            }
        )
        .task(id: model.libraryGeneration) {
            // Covers live in one folder per server; the demo's in its own (#8).
            let server = library.isDemo ? "demo" : model.choice?.serverID ?? "_"
            covers = CoverStore(library: model.library ?? UnreachableLibrary(), server: server)
        }
    }
}

/// Stands in for the server before it's reached: every request fails, so covers keep their
/// placeholders.
struct UnreachableLibrary: PlexLibrary {
    func sections() async throws -> [PlexSection] { throw PlexError.serverUnreachable }

    func artists(section: String, start: Int, size: Int) async throws -> PlexPage<PlexArtist> {
        throw PlexError.serverUnreachable
    }

    func albums(section: String, start: Int, size: Int) async throws -> PlexPage<PlexAlbum> {
        throw PlexError.serverUnreachable
    }

    func tracks(album ratingKey: String) async throws -> [PlexTrack] {
        throw PlexError.serverUnreachable
    }

    func cover(_ thumb: String, size: Int) async throws -> Data {
        throw PlexError.serverUnreachable
    }
}
