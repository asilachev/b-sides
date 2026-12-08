import BSidesKit
import SwiftUI

/// The Play button under the shelf (#43), as in the design's `02 Shelf` → Crate Actions: a black
/// capsule with a play icon. "Open album" and "Add to queue" join it with their own issues.
struct ShelfPlayButton: View {
    let album: ShelfAlbum
    let play: (ShelfAlbum) -> Void

    var body: some View {
        Button {
            play(album)
        } label: {
            Label("Play", systemImage: "play.fill")
                .font(.system(size: 15, weight: .semibold))
                .labelStyle(.titleAndIcon)
                .padding(.horizontal, 22)
                .frame(height: 46)
                .foregroundStyle(.white)
                .background(Palette.ink, in: .capsule)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Play \(album.title)")
        .padding(.top, 12)
    }
}
