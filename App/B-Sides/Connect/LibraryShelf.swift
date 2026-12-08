import BSidesKit
import Foundation
import SwiftUI

/// The loaded library on the shelf (#13), with the covers `ReadyView` keeps for it.
///
/// A shelf opened from the cache shows before the server answers; its covers keep their coloured
/// placeholders until the refresh behind it reaches the server.
struct LibraryShelf: View {
    let model: ConnectModel
    let library: LoadedLibrary
    let covers: CoverStore
    /// The Mac window's link to the shelf (#22).
    var selection: ShelfSelection?
    @Environment(\.playback) private var playback

    var body: some View {
        // In the order the user chose, remembered across launches (#14).
        SortedShelf(
            library: library.albums,
            covers: covers,
            position: BSidesApp.launchPosition,
            fling: BSidesApp.launchFling,
            onPlay: playback.map { playback in
                { album in Task { await playback.play(album: album.id, from: model) } }
            },
            selection: selection
        )
        .task(id: library) {
            #if os(macOS)
            // The other sorts, ready before they're clicked (#149). The iPhone sorts less often
            // and has less memory to spare, so it arranges a sort when it's chosen.
            await ShelfCache.shared.prepare(library.albums)
            #else
            // An earlier library's shelves go (#149).
            ShelfCache.shared.open(library.albums)
            #endif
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
