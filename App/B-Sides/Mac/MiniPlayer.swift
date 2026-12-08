#if os(macOS)
import BSidesKit
import SwiftUI

/// The mini player (#22): a small window with the playing album's cover, the track and artist,
/// and the transport with shuffle and repeat at its ends (#77), with the seekprint under them
/// (#79), opened from the Window menu; a click on the cover or the title goes back to the album
/// on the shelf (#86). The design hasn't drawn it yet (#4), so it follows the inspector's look.
struct MiniPlayer: View {
    let model: ConnectModel
    @Environment(\.playback) private var playback
    @Environment(\.goToPlaying) private var goToPlaying
    @State private var covers: CoverStore?

    var body: some View {
        VStack(spacing: 10) {
            row
            // Where the track is, over its loudness, as in the inspector (#79).
            if let playback {
                PlaybackScrubber(playback: playback, height: 22)
            }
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

    private var row: some View {
        HStack(spacing: 12) {
            goToAlbum {
                HStack(spacing: 12) {
                    cover
                        .frame(width: 64, height: 64)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(playback?.track?.title ?? "Nothing Playing")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Palette.ink)
                        Text(subtitle)
                            .font(.system(size: 12))
                            .foregroundStyle(Palette.ink2)
                    }
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            HStack(spacing: 14) {
                // Shuffle and repeat at either end, as in Now Playing (#77).
                if let player = playback?.player {
                    ShuffleButton(player: player, size: 11)
                }
                // Help tags on the icon-only buttons, with their keys (HIG → Buttons, #201).
                Button("Previous", systemImage: "backward.fill") { Task { await playback?.previous() } }
                    .disabled(!hasTrack)
                    .help("Previous (\(MacCommand.previousTrack.shortcut.description))")
                Button(isPlaying ? "Pause" : "Play", systemImage: isPlaying ? "pause.fill" : "play.fill") {
                    Task { await playback?.player.togglePlayPause() }
                }
                .font(.system(size: 20))
                .disabled(!hasTrack)
                .help(isPlaying ? "Pause" : "Play")
                Button("Next", systemImage: "forward.fill") { Task { await playback?.next() } }
                    .disabled(!hasTrack)
                    .help("Next (\(MacCommand.nextTrack.shortcut.description))")
                if let player = playback?.player {
                    RepeatButton(player: player, size: 11)
                }
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.plain)
            .foregroundStyle(Palette.ink)
        }
    }

    /// A click on the cover or the title brings the library window forward with its shelf
    /// rolled to the album that plays (#86), as ⌘L does.
    @ViewBuilder
    private func goToAlbum(@ViewBuilder _ label: () -> some View) -> some View {
        if let goToPlaying, GoToPlaying.isAvailable(model: model, playback: playback) {
            Button {
                goToPlaying.request()
            } label: {
                label()
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help("Go to the album on the shelf (⌘L)")
            .accessibilityHint("Goes to the album on the shelf")
        } else {
            label()
        }
    }

    private var hasTrack: Bool { playback?.hasTrack ?? false }

    private var isPlaying: Bool { playback?.isPlaying ?? false }

    private var subtitle: String {
        guard let track = playback?.track else { return "Play an album from the shelf." }
        return "\(track.artist) — \(track.album)"
    }

    /// The playing album, found in the loaded library by its title and artist: a track knows
    /// its album's name, not its key. A compilation's track names its own artist, so the title
    /// alone is the fallback.
    private var album: ShelfAlbum? {
        guard let track = playback?.track, case .ready(let library) = model.phase else { return nil }
        let match =
            library.albums.first { $0.title == track.album && ($0.artistName ?? "") == track.artist }
            ?? library.albums.first { $0.title == track.album }
        return match.map(ShelfAlbum.init)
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
