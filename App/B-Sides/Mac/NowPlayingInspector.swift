#if os(macOS)
import BSidesKit
import SwiftUI
import os

/// The inspector's Now Playing pane (frame `Mac · Shelf` → Inspector, #70): the playing album's
/// cover, the track and its artist, a scrubber with elapsed and remaining time that seeks, the
/// transport, the volume, and Up Next (docs/design.md → The queue). A click on the cover or the
/// title goes back to the album on the shelf (#86).
///
/// The frame's shuffle and repeat (#77), format badge and rating (#78), seekprint (#79) and the
/// Lyrics and About tabs (#80) come with their own issues; the queue shows without tabs until
/// there's a second one.
struct NowPlayingInspector: View {
    let model: ConnectModel
    let playback: AppPlayback
    let library: LoadedLibrary
    let covers: CoverStore

    @Environment(\.goToPlaying) private var goToPlaying

    private let coverSize = 300.0

    private var player: Player { playback.player }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                goToAlbum {
                    InspectorCover(album: album, covers: covers, size: coverSize)
                        .shadow(color: .black.opacity(0.18), radius: 14, y: 8)
                }
                titleBlock
                PlaybackScrubber(player: player)
                    .padding(.top, 4)
                transport
                VolumeSlider(playback: playback)
                UpNextList(model: model, playback: playback, library: library, covers: covers)
                    .padding(.top, 12)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 20)
        }
    }

    /// The playing track's album on the shelf, for its cover.
    private var album: ShelfAlbum? {
        guard let track = player.track else { return nil }
        return library.album(id: track.albumID, title: track.album, artist: track.artist).map(ShelfAlbum.init)
    }

    /// A click on the cover or the title rolls the shelf back to the album that plays and
    /// selects it ("Go to Current Song", ⌘L, #86); nothing to click when it isn't on the shelf.
    @ViewBuilder
    private func goToAlbum(@ViewBuilder _ label: () -> some View) -> some View {
        if let album, let goToPlaying {
            Button {
                goToPlaying.request()
            } label: {
                label()
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help("Go to the album on the shelf (⌘L)")
            .accessibilityHint("Goes to \(album.title) on the shelf")
        } else {
            label()
        }
    }

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 3) {
            goToAlbum {
                Text(player.track?.title ?? (player.status == .loading ? "Loading…" : "Nothing Playing"))
                    .font(Typeface.display(30))
                    .tracking(-0.6)
                    .foregroundStyle(Palette.ink)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            Group {
                if let track = player.track {
                    Text([track.artist, track.album].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Palette.accent)
                        .lineLimit(1)
                }
                if let error = player.error {
                    Text(error.description)
                        .font(.callout)
                        .foregroundStyle(Palette.ink2)
                        .lineLimit(3)
                        .padding(.top, 4)
                }
            }
            .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Previous, play or pause in a black circle, next, where the frame puts them (frame →
    /// Inspector Transport).
    private var transport: some View {
        let hasTrack = playback.hasTrack
        return HStack(spacing: 37) {
            Button("Previous", systemImage: "backward.fill") { Task { await playback.previous() } }
                .font(.system(size: 22))
                .disabled(!hasTrack)
            Button {
                Task { await player.togglePlayPause() }
            } label: {
                Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 22))
                    .foregroundStyle(.white)
                    .frame(width: 56, height: 56)
                    .background(Palette.ink, in: .circle)
            }
            .accessibilityLabel(playback.isPlaying ? "Pause" : "Play")
            .disabled(!hasTrack)
            Button("Next", systemImage: "forward.fill") { Task { await playback.next() } }
                .font(.system(size: 22))
                .disabled(!hasTrack)
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.plain)
        .foregroundStyle(Palette.ink)
        .frame(maxWidth: .infinity)
    }
}

/// The scrubber (frame → Inspector Scrubber): where playback is, elapsed on the left and what
/// remains on the right. A drag shows where it will land and seeks when let go; a click seeks
/// there. `PlaybackTimes` in BSidesKit does the sums.
private struct PlaybackScrubber: View {
    let player: Player
    /// Where the scrubber is being dragged to, from 0 to 1, while it is.
    @State private var dragged: Double?

    var body: some View {
        let times = PlaybackTimes(elapsed: player.elapsed, duration: player.duration)
        let shown = dragged.map(times.scrubbed(to:)) ?? times
        VStack(spacing: 6) {
            Slider(
                value: Binding(
                    get: { dragged ?? times.fraction },
                    set: { value in
                        if dragged != nil {
                            dragged = value
                        } else if let seconds = times.seconds(atFraction: value) {
                            player.seek(to: seconds)
                        }
                    }),
                in: 0...1
            ) {
                Text("Position")
            } onEditingChanged: { editing in
                if editing {
                    dragged = times.fraction
                } else {
                    if let dragged, let seconds = times.seconds(atFraction: dragged) {
                        player.seek(to: seconds)
                    }
                    dragged = nil
                }
            }
            .labelsHidden()
            .controlSize(.small)
            .tint(Palette.accent)
            .disabled(player.track == nil || player.duration == nil)
            .accessibilityValue("\(shown.elapsedText) of \(PlaybackTimes.format(times.duration ?? 0))")
            HStack {
                Text(shown.elapsedText)
                    .foregroundStyle(Palette.ink)
                Spacer()
                Text(shown.remainingText ?? "")
                    .foregroundStyle(Palette.ink2)
            }
            .font(Typeface.mono(10, weight: .medium))
            .monospacedDigit()
            .accessibilityHidden(true)
        }
    }
}

/// The volume (frame → Volume), the player's own, between a quiet and a loud speaker. The
/// Controls menu moves it a step with ⌘↑ and ⌘↓.
private struct VolumeSlider: View {
    let playback: AppPlayback

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "speaker.fill")
            Slider(
                value: Binding(get: { playback.player.volume }, set: { playback.setVolume($0) }),
                in: 0...1
            ) {
                Text("Volume")
            }
            .labelsHidden()
            .controlSize(.mini)
            .tint(Palette.ink)
            Image(systemName: "speaker.wave.3.fill")
        }
        .font(.system(size: 11))
        .foregroundStyle(Palette.ink3)
    }
}

/// Up Next (frame → Inspector Queue; docs/design.md → The queue): "YOUR QUEUE" with what the
/// user queued and a Clear button, then "NEXT FROM" with the rest of the album, in the order
/// they play (`QueueDisplay` in BSidesKit). A click plays a track; its menu also removes it.
private struct UpNextList: View {
    let model: ConnectModel
    let playback: AppPlayback
    let library: LoadedLibrary
    let covers: CoverStore

    /// The rows' titles, from the tracks the app listed.
    @State private var infos: [String: TrackInfo] = [:]
    /// The tracks looked up so far: one still missing from `infos` is unknown, not loading.
    @State private var lookedUp: Set<String> = []

    private var player: Player { playback.player }

    var body: some View {
        let display = QueueDisplay(player.queue)
        VStack(alignment: .leading, spacing: 2) {
            if display.isEmpty {
                header("Up Next")
                Text(playback.hasTrack ? "Nothing plays after this track." : "Play an album from the shelf.")
                    .font(.callout)
                    .foregroundStyle(Palette.ink2)
                    .padding(.vertical, 6)
            }
            if !display.upNext.isEmpty {
                HStack {
                    header("Your Queue · \(display.upNext.count)")
                    Spacer()
                    Button("CLEAR") { Task { await player.editQueue { $0.clearUpNext() } } }
                        .buttonStyle(.plain)
                        .font(Typeface.mono(9.5, weight: .semibold))
                        .tracking(0.8)
                        .foregroundStyle(Palette.accent)
                        .accessibilityLabel("Clear your queue")
                }
                ForEach(display.upNext) { row in
                    rowButton(row) {
                        QueuedRow(
                            info: infos[row.item], isPending: !lookedUp.contains(row.item),
                            album: album(of: infos[row.item]), covers: covers)
                    }
                }
            }
            if !display.rest.isEmpty {
                header("Next From · \(sourceTitle(display))")
                    .padding(.top, display.upNext.isEmpty ? 0 : 8)
                ForEach(display.rest) { row in
                    rowButton(row) {
                        SourceRow(row: row, info: infos[row.item], isPending: !lookedUp.contains(row.item))
                    }
                }
            }
        }
        // Again once the restored track arrives at launch: its album names the rest (#70).
        .task(id: Lookup(items: display.items, album: player.track?.albumID)) {
            infos = await playback.catalog.infos(
                for: display.items, learningAlbum: player.track?.albumID, from: model.library)
            lookedUp = Set(display.items)
            #if DEBUG
                // What Up Next lists, for checking a run without a screenshot. Only an isolated
                // run, which never holds the owner's library, logs titles (AGENTS.md → Running the
                // app, #74).
                guard StorageLocation.isIsolated else { return }
                let titles = display.items.map { infos[$0]?.title ?? "?" }.joined(separator: ", ")
                Logger(subsystem: "com.silachev.bsides", category: "mac").notice(
                    "Up Next: \(display.upNext.count) queued, \(display.rest.count) from \(sourceTitle(display), privacy: .public): \(titles, privacy: .public)")
            #endif
        }
    }

    private struct Lookup: Hashable {
        var items: [String]
        var album: String?
    }

    private func header(_ title: String) -> some View {
        Text(title.uppercased())
            .font(Typeface.mono(9.5, weight: .semibold))
            .tracking(0.8)
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
            .padding(.vertical, 5)
            .accessibilityAddTraits(.isHeader)
    }

    /// "DUMMY": the album the rest of the source comes from.
    private func sourceTitle(_ display: QueueDisplay) -> String {
        display.rest.first.flatMap { infos[$0.item]?.album } ?? player.track?.album ?? "the Album"
    }

    private func album(of info: TrackInfo?) -> ShelfAlbum? {
        guard let info else { return nil }
        return library.album(id: info.albumID, title: info.album, artist: info.artist).map(ShelfAlbum.init)
    }

    private func rowButton(_ row: QueueDisplay.Row, @ViewBuilder label: () -> some View) -> some View {
        let title = infos[row.item]?.title ?? "this track"
        return Button {
            Task { await player.editQueue { $0.jump(to: row.id) } }
        } label: {
            label()
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Play \(title)")
        .contextMenu {
            Button("Play") { Task { await player.editQueue { $0.jump(to: row.id) } } }
            Button("Remove from Queue") { Task { await player.editQueue { $0.remove(row.id) } } }
        }
    }
}

/// A track the user queued: its album's cover, title and artist (frame → Ins Queue Row).
private struct QueuedRow: View {
    let info: TrackInfo?
    let isPending: Bool
    let album: ShelfAlbum?
    let covers: CoverStore

    var body: some View {
        HStack(spacing: 10) {
            InspectorCover(album: album, covers: covers, size: 34)
                .frame(width: 34, height: 34)
            QueueRowText(title: info?.title, isPending: isPending, subtitle: info?.artist ?? "")
        }
        .padding(.vertical, 5)
        .contentShape(.rect)
    }
}

/// A track from the rest of the album: its number in a well, title and length (frame → Ins
/// Queue Row with Ins Queue Num).
private struct SourceRow: View {
    let row: QueueDisplay.Row
    let info: TrackInfo?
    let isPending: Bool

    var body: some View {
        HStack(spacing: 10) {
            Text(row.number(trackNumber: info?.trackNumber))
                .font(Typeface.mono(10, weight: .medium))
                .foregroundStyle(Palette.ink2)
                .frame(width: 34, height: 34)
                .background(Palette.panel, in: .rect(cornerRadius: 4))
            QueueRowText(
                title: info?.title, isPending: isPending,
                subtitle: info?.duration.map(PlaybackTimes.format) ?? "")
        }
        .padding(.vertical, 5)
        .contentShape(.rect)
    }
}

private struct QueueRowText: View {
    let title: String?
    /// Whether the title is still being looked up.
    let isPending: Bool
    let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title ?? (isPending ? "Loading…" : "Unknown Track"))
                .font(.system(size: 13))
                .foregroundStyle(title == nil ? Palette.ink3 : Palette.ink)
            Text(subtitle)
                .font(.system(size: 11.5))
                .foregroundStyle(Palette.ink2)
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
#endif
