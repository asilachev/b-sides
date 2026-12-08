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

/// A small transport for the Mac's toolbar (#43): what plays, back, play or pause, and next. It
/// shows while the inspector is hidden or shows the album, so the window always has a transport;
/// the inspector's Now Playing has the full one (#70).
struct ToolbarTransport: View {
    let player: Player

    var body: some View {
        HStack(spacing: 12) {
            Button("Previous", systemImage: "backward.fill") {
                Task { await player.previous() }
            }
            .disabled(player.queue.current == nil)
            Button(isPlaying ? "Pause" : "Play", systemImage: isPlaying ? "pause.fill" : "play.fill") {
                Task { await player.togglePlayPause() }
            }
            .disabled(player.queue.current == nil)
            Button("Next", systemImage: "forward.fill") {
                Task { await player.next() }
            }
            .disabled(player.queue.current == nil)
            if let track = player.track {
                VStack(alignment: .leading, spacing: 0) {
                    Text(track.title)
                        .font(.callout.weight(.semibold))
                    Text(track.artist)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .lineLimit(1)
                .frame(maxWidth: 220, alignment: .leading)
            } else if let error = player.error {
                Text(error.description)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .frame(maxWidth: 220, alignment: .leading)
            }
        }
        .labelStyle(.iconOnly)
    }

    private var isPlaying: Bool {
        player.status == .playing || player.status == .loading
    }
}
