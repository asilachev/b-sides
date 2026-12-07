import BSidesKit
import SwiftUI

/// The loaded library on the shelf. Until the shelf view (#13) lands, the placeholder shelf with
/// the library's name and size.
struct LibraryShelf: View {
    let model: ConnectModel
    let library: LoadedLibrary

    var body: some View {
        ShelfPlaceholder(title: library.title, albumCount: library.albums.count)
    }
}
