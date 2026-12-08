import BSidesKit
import SwiftUI

/// An album's download, as a button (#23, docs/design.md → Offline): Download, then a ring that
/// fills as its tracks arrive (a click cancels), then a tick that offers to remove it. In ink,
/// as the rest of the grayscale interface (#102).
struct AlbumDownloadButton: View {
    let album: ShelfAlbum
    /// Its side in points.
    var size: Double = 32

    @Environment(\.playback) private var playback
    @State private var confirmsRemoval = false

    var body: some View {
        if let playback {
            let status = playback.offline.status(album: album.id)
            Button {
                if status == nil {
                    Task { await playback.download(album) }
                } else {
                    confirmsRemoval = true
                }
            } label: {
                icon(status)
                    .frame(width: size, height: size)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            // A new download needs the server, for the album's tracks.
            .disabled(status == nil && !playback.canDownload)
            .help(help(status))
            .accessibilityLabel(help(status))
            .confirmationDialog(
                status?.isComplete == true ? "Remove the download?" : "Cancel the download?",
                isPresented: $confirmsRemoval, titleVisibility: .visible
            ) {
                Button(status?.isComplete == true ? "Remove Download" : "Cancel Download", role: .destructive) {
                    Task { await playback.offline.removeDownload(album: album.id) }
                }
            } message: {
                Text("\(album.title) streams from the server again.")
            }
        }
    }

    @ViewBuilder
    private func icon(_ status: DownloadStatus?) -> some View {
        if let status, status.isComplete {
            Image(systemName: "checkmark.circle.fill")
                .resizable()
                .foregroundStyle(Palette.ink)
        } else if let status {
            ZStack {
                Circle().stroke(Palette.ink.opacity(0.15), lineWidth: 2.5)
                Circle()
                    .trim(from: 0, to: max(status.fraction, 0.03))
                    .stroke(Palette.ink, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Image(systemName: status.isActive ? "stop.fill" : "clock")
                    .font(.system(size: size * 0.32, weight: .bold))
                    .foregroundStyle(Palette.ink)
            }
            .padding(2)
        } else {
            Image(systemName: "arrow.down.circle")
                .resizable()
                .fontWeight(.light)
                .foregroundStyle(Palette.ink)
        }
    }

    private func help(_ status: DownloadStatus?) -> String {
        guard let status else { return "Download \(album.title)" }
        if status.isComplete { return "Downloaded. Remove \(album.title)" }
        return "Downloading \(status.onDisk) of \(status.total). Cancel"
    }
}

/// An album's download as a menu item (#150): Download, Cancel Download while its tracks
/// arrive, or Remove Download once it's on disk. The context menus on the shelf, the grids and
/// the list, and Now Playing's, share it, so every album offers its download wherever it shows.
/// A menu is already a deliberate choice, so removing asks nothing more, as the Offline view's
/// menu does.
struct AlbumDownloadMenuItem: View {
    let album: ShelfAlbum

    @Environment(\.playback) private var playback

    var body: some View {
        if let playback {
            let status = playback.offline.status(album: album.id)
            if let status {
                Button(
                    status.isComplete ? "Remove Download" : "Cancel Download",
                    systemImage: status.isComplete ? "trash" : "xmark.circle",
                    role: .destructive
                ) {
                    Task { await playback.offline.removeDownload(album: album.id) }
                }
            } else {
                Button("Download", systemImage: "arrow.down.circle") {
                    Task { await playback.download(album) }
                }
                // A new download needs the server, for the album's tracks.
                .disabled(!playback.canDownload)
            }
        }
    }
}

/// The context menu of an album on the shelf, in a grid or as Now Playing's cover (#150): Play
/// when there's a way to, then its download.
struct AlbumContextMenu: View {
    let album: ShelfAlbum
    var play: ((ShelfAlbum) -> Void)?

    var body: some View {
        if let play {
            Button("Play", systemImage: "play.fill") { play(album) }
            Divider()
        }
        AlbumDownloadMenuItem(album: album)
    }
}

/// The downloads in Settings → Storage on the iPhone, which has no Offline view yet (#23): each
/// album with its size; swipe to remove.
struct DownloadsSettingsList: View {
    let offline: OfflineAudio

    var body: some View {
        ForEach(offline.downloads) { status in
            VStack(alignment: .leading, spacing: 2) {
                Text(status.album.title)
                Text("\(status.album.artist) · \(status.summary(bytes: StorageSettingsSection.bytes(status.bytes)))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .swipeActions {
                Button("Remove", role: .destructive) {
                    Task { await offline.removeDownload(album: status.id) }
                }
            }
            .contextMenu {
                Button("Remove Download", role: .destructive) {
                    Task { await offline.removeDownload(album: status.id) }
                }
            }
        }
    }
}
