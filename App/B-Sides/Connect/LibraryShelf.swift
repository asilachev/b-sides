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
    @State private var covers = CoverStore(library: UnreachableLibrary())

    var body: some View {
        ShelfScreen(
            albums: library.albums.map(ShelfAlbum.init),
            covers: covers,
            position: BSidesApp.launchPosition,
            fling: BSidesApp.launchFling
        )
        .task(id: model.libraryGeneration) {
            covers = CoverStore(library: model.library ?? UnreachableLibrary())
        }
    }
}

extension ShelfAlbum {
    /// An album from the library cache (#7), as the shelf draws it.
    init(_ album: Album) {
        id = album.id
        title = album.title
        artist = album.artistName ?? "Unknown Artist"
        year = album.year
        trackCount = album.trackCount
        genre = album.genres.first
        thumb = album.thumb
        // The top-left corner is the cover's background, as in `init(_: PlexAlbum)`.
        let colour = album.coverColors.flatMap { RGB(hex: $0.topLeft) } ?? Self.unknownColour
        spine = colour
        ink = SpineInk(red: colour.red, green: colour.green, blue: colour.blue)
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
