#if os(macOS)
import BSidesKit
import SwiftUI

/// The mini player (#22): a small window with the playing album's cover, the track and artist,
/// and the transport, opened from the Window menu. The design hasn't drawn it yet (#4), so it
/// follows the inspector's look.
struct MiniPlayer: View {
    let model: ConnectModel
    @Environment(Playback.self) private var playback
    @State private var covers: CoverStore?

    var body: some View {
        HStack(spacing: 12) {
            cover
                .frame(width: 64, height: 64)
            VStack(alignment: .leading, spacing: 2) {
                Text(playback.track?.title ?? "Nothing Playing")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.accent)
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 14) {
                Button("Previous", systemImage: "backward.fill") { Task { await playback.previous() } }
                    .disabled(!playback.hasTrack)
                Button(playback.isPlaying ? "Pause" : "Play", systemImage: playback.isPlaying ? "pause.fill" : "play.fill") {
                    Task { await playback.playPause { [] } }
                }
                .font(.system(size: 20))
                .disabled(!playback.hasTrack)
                Button("Next", systemImage: "forward.fill") { Task { await playback.next() } }
                    .disabled(!playback.hasTrack)
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.plain)
            .foregroundStyle(Palette.ink)
        }
        .padding(12)
        .frame(width: 380)
        .background(Palette.background)
        .environment(\.colorScheme, .light)
        .task(id: model.libraryGeneration) {
            // The same folders as the shelf's covers (`ReadyView`), so they come from the disk.
            let isDemo = if case .ready(let library) = model.phase { library.isDemo } else { false }
            let server = isDemo ? "demo" : model.choice?.serverID ?? "_"
            covers = model.library.map { CoverStore(library: $0, server: server) }
        }
    }

    private var subtitle: String {
        guard let track = playback.track else { return "Play an album from the shelf." }
        return "\(track.artist) — \(track.album)"
    }

    /// The playing album, found in the loaded library by its title and artist: a track knows
    /// its album's name, not its key.
    private var album: ShelfAlbum? {
        guard let track = playback.track, case .ready(let library) = model.phase else { return nil }
        return library.albums
            .first { $0.title == track.album && ($0.artistName ?? "") == track.artist }
            .map(ShelfAlbum.init)
    }

    @ViewBuilder
    private var cover: some View {
        if let album, let covers {
            ZStack {
                covers.dressed(album).spine.color
                if let image = covers.image(album, pixels: 128) {
                    Image(decorative: image, scale: 1).resizable()
                }
            }
            .task(id: album.id) { await covers.load(album, pixels: 128) }
        } else {
            RoundedRectangle(cornerRadius: 4)
                .fill(Palette.ink3.opacity(0.25))
                .overlay {
                    Image(systemName: "music.note")
                        .font(.title2)
                        .foregroundStyle(Palette.ink3)
                }
        }
    }
}
#endif
