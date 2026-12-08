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
