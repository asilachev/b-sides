#if os(macOS)
import BSidesKit
import SwiftUI

/// The sidebar's Offline (#23, docs/design.md → Offline): the albums downloaded to this Mac,
/// newest first, each with its cover, its size or how far it got, and a button to remove or
/// cancel it. A double click plays it, from disk.
struct MacOfflineView: View {
    let model: ConnectModel
    let library: LoadedLibrary
    let covers: CoverStore

    @Environment(\.playback) private var playback

    var body: some View {
        Group {
            if let offline = playback?.offline, !offline.downloads.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(kicker(offline).uppercased())
                            .font(Typeface.mono(10, weight: .medium))
                            .tracking(0.8)
                            .foregroundStyle(Palette.ink2)
                        Text("Offline")
                            .font(Typeface.display(34))
                            .foregroundStyle(Palette.ink)
                    }
                    .padding(.horizontal, ShelfLayout.macMargin)
                    .padding(.top, 18)
                    .padding(.bottom, 10)
                    List(offline.downloads) { status in
                        row(status, offline: offline)
                            .listRowSeparator(.visible)
                    }
                    .listStyle(.inset)
                    .scrollContentBackground(.hidden)
                }
            } else {
                ContentUnavailableView(
                    "No Downloads", systemImage: "arrow.down.circle",
                    description: Text("Albums you download to this Mac show here, and play without the network. Download one from its Album pane."))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Palette.background)
        .environment(\.colorScheme, .light)
    }

    /// "4 ALBUMS · 1.2 GB".
    private func kicker(_ offline: OfflineAudio) -> String {
        let count = offline.downloads.count
        return "\(count) \(count == 1 ? "album" : "albums") · \(StorageSettingsSection.bytes(offline.downloadUsage))"
    }

    private func row(_ status: DownloadStatus, offline: OfflineAudio) -> some View {
        let album = shelfAlbum(status)
        return HStack(spacing: 12) {
            InspectorCover(album: album, covers: covers, size: 44)
                .frame(width: 44, height: 44)
                .clipShape(.rect(cornerRadius: 3))
            VStack(alignment: .leading, spacing: 3) {
                Text(status.album.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                Text(status.album.artist)
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.ink2)
                if !status.isComplete {
                    ProgressView(value: status.fraction)
                        .tint(Palette.ink)
                        .frame(maxWidth: 220)
                }
            }
            .lineLimit(1)
            Spacer()
            Text(status.summary(bytes: StorageSettingsSection.bytes(status.bytes)))
                .font(Typeface.mono(11, relativeTo: .body))
                .foregroundStyle(Palette.ink2)
            Button {
                Task { await offline.removeDownload(album: status.id) }
            } label: {
                Image(systemName: status.isComplete ? "trash" : "xmark.circle")
            }
            .buttonStyle(.borderless)
            .help(status.isComplete ? "Remove Download" : "Cancel Download")
        }
        .padding(.vertical, 4)
        .contentShape(.rect)
        .onTapGesture(count: 2) { play(status) }
        .contextMenu {
            Button("Play") { play(status) }
            Button(status.isComplete ? "Remove Download" : "Cancel Download", role: .destructive) {
                Task { await offline.removeDownload(album: status.id) }
            }
        }
    }

    /// The album as the shelf has it, for its cover; a download of an album the library no
    /// longer lists still shows, with a drawn cover.
    private func shelfAlbum(_ status: DownloadStatus) -> ShelfAlbum? {
        library.albums.first { $0.id == status.id }.map(ShelfAlbum.init)
    }

    private func play(_ status: DownloadStatus) {
        guard let playback else { return }
        Task { await playback.play(album: status.id, from: model) }
    }
}
#endif
