import BSidesKit
import SwiftUI

extension View {
    /// Dims an album that can't play now: the server can't be reached and none of its tracks
    /// are on disk (#128, docs/design.md → Offline).
    func dimmedWhenOffline(_ albumID: String) -> some View {
        modifier(OfflineDimming(albumID: albumID))
    }
}

private struct OfflineDimming: ViewModifier {
    let albumID: String
    @Environment(\.playback) private var playback

    func body(content: Content) -> some View {
        let playable = playback?.offline.availability.canPlay(album: albumID) ?? true
        content.opacity(playable ? 1 : OfflineAvailability.dimmedOpacity)
    }
}

/// Settings → Storage (#128): how much music is kept on this device for replays and for when
/// the server can't be reached, the limit, and a button to remove it.
struct StorageSettingsSection: View {
    @Environment(\.playback) private var playback
    @State private var confirmsRemoval = false

    var body: some View {
        if let offline = playback?.offline {
            Section {
                LabeledContent("On This Device", value: Self.bytes(offline.usage))
                Picker("Keep Up To", selection: limit(offline)) {
                    ForEach(AudioCacheLimit.choices, id: \.self) { bytes in
                        Text(Self.bytes(bytes)).tag(bytes)
                    }
                }
                Button("Remove Music From This Device", role: .destructive) {
                    confirmsRemoval = true
                }
                .disabled(offline.usage == 0)
            } header: {
                Text("Storage")
            } footer: {
                Text(
                    "Tracks you play, and the next ones in the queue, stay on this device, so they play again without the network and when the server can't be reached. The oldest go first when the limit is reached."
                )
            }
            .confirmationDialog(
                "Remove the music kept on this device?", isPresented: $confirmsRemoval,
                titleVisibility: .visible
            ) {
                Button("Remove", role: .destructive) {
                    Task { await offline.removeAll() }
                }
            } message: {
                Text("It streams from the server again when you play it.")
            }
        }
    }

    private func limit(_ offline: OfflineAudio) -> Binding<Int64> {
        Binding {
            AudioCacheLimit.choices.contains(offline.limit) ? offline.limit : AudioCacheLimit.standard
        } set: { bytes in
            Task { await offline.setLimit(bytes) }
        }
    }

    static func bytes(_ count: Int64) -> String {
        count.formatted(.byteCount(style: .file))
    }
}
