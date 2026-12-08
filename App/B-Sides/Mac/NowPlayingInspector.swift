#if os(macOS)
import BSidesKit
import SwiftUI
import os

/// The inspector's Now Playing pane (frame `Mac · Shelf` → Inspector, #70): the playing album's
/// cover, the track and its artist, the seekprint scrubber with elapsed and remaining time
/// (#79), the transport, the volume, and Up Next (docs/design.md → The queue). A click on the
/// cover or the title goes back to the album on the shelf (#86). Under the cover, the track's
/// format badge and its rating (#78).
///
/// Under the volume, the tabs (#80): Up Next, the track's lyrics, and about its album and artist.
struct NowPlayingInspector: View {
    let model: ConnectModel
    let playback: AppPlayback
    let library: LoadedLibrary
    let covers: CoverStore

    @Environment(\.goToPlaying) private var goToPlaying
    /// Up Next, Lyrics or About (#80); Up Next at first, as the frame shows it.
    @State private var tab = InspectorTab.atLaunch

    private let coverSize = 300.0

    private var player: Player { playback.player }

    var body: some View {
        ScrollViewReader { scroller in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    goToAlbum {
                        InspectorCover(album: album, covers: covers, size: coverSize)
                            .shadow(color: .black.opacity(0.18), radius: 14, y: 8)
                    }
                    // Now Playing's menu: back to the album, and the playing album's download
                    // (#150).
                    .contextMenu { albumMenu }
                    if let item = player.track?.item {
                        TrackDetailsRow(playback: playback, item: item)
                    }
                    titleBlock
                    PlaybackScrubber(playback: playback)
                        .padding(.top, 4)
                    transport
                    VolumeSlider(playback: playback)
                    InspectorTabBar(tab: $tab)
                        .padding(.top, 8)
                    switch tab {
                    case .upNext:
                        UpNextList(model: model, playback: playback, library: library, covers: covers)
                    case .lyrics:
                        if let item = player.track?.item {
                            LyricsPane(playback: playback, item: item)
                        }
                    case .about:
                        AboutPane(playback: playback, library: library)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 20)
            }
            // The album's current track comes into view when it changes, scrolling no more than
            // it must, so the cover stays up while the album's first tracks play (#98).
            .onChange(of: QueueDisplay(player.queue).current?.id) { _, id in
                guard let id, tab == .upNext else { return }
                withAnimation(.easeInOut(duration: 0.3)) { scroller.scrollTo(id) }
            }
        }
    }

    /// The playing track's album on the shelf, for its cover.
    private var album: ShelfAlbum? {
        guard let track = player.track else { return nil }
        return library.album(id: track.albumID, title: track.album, artist: track.artist).map(ShelfAlbum.init)
    }

    /// The menu on Now Playing's cover and title: Go to Album (⌘L) and the album's download.
    @ViewBuilder
    private var albumMenu: some View {
        if let album {
            if let goToPlaying {
                Button("Go to Album", systemImage: "arrow.uturn.backward") { goToPlaying.request() }
                Divider()
            }
            AlbumDownloadMenuItem(album: album)
        }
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
            .contextMenu { albumMenu }
            Group {
                if let track = player.track {
                    Text([track.artist, track.album].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.system(size: 14))
                        .foregroundStyle(Palette.ink2)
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

    /// Shuffle, previous, play or pause in a black circle, next and repeat, where the frame puts
    /// them (frame → Inspector Transport; shuffle and repeat at either end, #77).
    private var transport: some View {
        HStack(spacing: 0) {
            ShuffleButton(player: player)
            Spacer(minLength: 8)
            trackButtons
            Spacer(minLength: 8)
            RepeatButton(player: player)
        }
    }

    private var trackButtons: some View {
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
            .focusEffectDisabled()
            Image(systemName: "speaker.wave.3.fill")
        }
        .font(.system(size: 11))
        .foregroundStyle(Palette.ink3)
    }
}

/// Up Next (frame → Inspector Queue; docs/design.md → The queue): "YOUR QUEUE" with what the
/// user queued and a Clear button, then "FROM" with the whole album, every track in order, the
/// played ones dimmed and the current one marked (#98; `QueueDisplay` in BSidesKit). A click
/// plays any track; the menu of one still to come also removes it or moves it up or down, and a
/// drag reorders it within its tier (#81; `PlayQueue.move`).
private struct UpNextList: View {
    let model: ConnectModel
    let playback: AppPlayback
    let library: LoadedLibrary
    let covers: CoverStore

    /// The rows' titles, from the tracks the app listed.
    @State private var infos: [String: TrackInfo] = [:]
    /// The tracks looked up so far: one still missing from `infos` is unknown, not loading.
    @State private var lookedUp: Set<String> = []
    /// The row a dragged row hovers over, which shows where it will land (#81).
    @State private var dropTarget: UUID?

    private var player: Player { playback.player }

    var body: some View {
        let display = QueueDisplay(player.queue)
        VStack(alignment: .leading, spacing: 2) {
            if display.upNext.isEmpty && display.album.isEmpty {
                header("Up Next")
                Text("Play an album from the shelf.")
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
                        .foregroundStyle(Palette.ink2)
                        .accessibilityLabel("Clear your queue")
                }
                ForEach(display.upNext) { row in
                    rowButton(row, movable: display.upNext) {
                        QueuedRow(
                            info: infos[row.item], isPending: !lookedUp.contains(row.item),
                            album: album(of: infos[row.item]), covers: covers)
                    }
                }
            }
            if !display.album.isEmpty {
                // The whole album, every track in order (#98): the played ones dimmed, the
                // current one marked, any of them a click away.
                header("From · \(sourceTitle(display))")
                    .padding(.top, display.upNext.isEmpty ? 0 : 8)
                ForEach(display.album) { row in
                    rowButton(row, movable: display.rest) {
                        SourceRow(row: row, info: infos[row.item], isPending: !lookedUp.contains(row.item))
                    }
                    .id(row.id)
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
                    "Up Next: \(display.upNext.count) queued, \(display.album.count) from \(sourceTitle(display), privacy: .public) (\(display.album.filter { $0.state == .played }.count) played, current \(display.current?.position.map(String.init) ?? "none", privacy: .public)): \(titles, privacy: .public)")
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

    /// "DUMMY": the album the source comes from.
    private func sourceTitle(_ display: QueueDisplay) -> String {
        display.album.first.flatMap { infos[$0.item]?.album } ?? player.track?.album ?? "the Album"
    }

    private func album(of info: TrackInfo?) -> ShelfAlbum? {
        guard let info else { return nil }
        return library.album(id: info.albumID, title: info.album, artist: info.artist).map(ShelfAlbum.init)
    }

    /// A row: a click plays it. One still to come can be dragged onto another of `movable`, its
    /// tier's rows still to come, to take its place, and its menu moves it a row up or down too.
    private func rowButton(
        _ row: QueueDisplay.Row, movable: [QueueDisplay.Row], @ViewBuilder label: () -> some View
    ) -> some View {
        let title = infos[row.item]?.title ?? "this track"
        let place = movable.firstIndex { $0.id == row.id }
        let above = place.flatMap { $0 > 0 ? movable[$0 - 1].id : nil }
        let below = place.flatMap { $0 + 1 < movable.count ? movable[$0 + 1].id : nil }
        return Button {
            Task { await player.editQueue { $0.jump(to: row.id) } }
        } label: {
            label()
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Play \(title)")
        .contextMenu {
            Button("Play") { Task { await player.editQueue { $0.jump(to: row.id) } } }
            // The current track and what already played stay (`PlayQueue.remove`, `move`).
            if row.state == .upcoming {
                if let above {
                    Button("Move Up") { move(row.id, to: above) }
                }
                if let below {
                    Button("Move Down") { move(row.id, to: below) }
                }
                Button("Remove from Queue") { Task { await player.editQueue { $0.remove(row.id) } } }
            }
        }
        .modifier(QueueRowDrag(
            row: row, isMovable: place != nil, movable: Set(movable.map(\.id)),
            target: $dropTarget, move: move))
    }

    private func move(_ id: UUID, to target: UUID) {
        Task { await player.editQueue { $0.move(id, to: target) } }
    }
}

/// Dragging rows to reorder Up Next (#81): a row still to come drags its entry's id, and a row of
/// the same tier takes the drop, shaded while the drag hovers over it.
private struct QueueRowDrag: ViewModifier {
    let row: QueueDisplay.Row
    let isMovable: Bool
    /// The rows a drop here may come from: the same tier's rows still to come.
    let movable: Set<UUID>
    @Binding var target: UUID?
    let move: (UUID, UUID) -> Void

    func body(content: Content) -> some View {
        if isMovable {
            content
                .draggable(row.id.uuidString)
                .dropDestination(for: String.self) { items, _ in
                    target = nil
                    guard let id = items.first.flatMap(UUID.init(uuidString:)), movable.contains(id),
                        id != row.id
                    else { return false }
                    move(id, row.id)
                    return true
                } isTargeted: { hovering in
                    if hovering {
                        target = row.id
                    } else if target == row.id {
                        target = nil
                    }
                }
                // The row the drop takes the place of, in the wells' grey: a dragged row lands
                // there, after it going down and before it going up (`PlayQueue.move`).
                .background(target == row.id ? Palette.panel : .clear, in: .rect(cornerRadius: 4))
        } else {
            content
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

/// A track of the album: its number in a well, title and length (frame → Ins Queue Row with Ins
/// Queue Num); dimmed once played, and a speaker in the accent for the current one (#98).
private struct SourceRow: View {
    let row: QueueDisplay.Row
    let info: TrackInfo?
    let isPending: Bool

    var body: some View {
        let isCurrent = row.state == .current
        HStack(spacing: 10) {
            ZStack {
                if isCurrent {
                    // The current track: a speaker in the accent, as the Album pane marks it.
                    Image(systemName: "speaker.wave.2.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Palette.accent)
                } else {
                    Text(row.number(trackNumber: info?.trackNumber))
                        .font(Typeface.mono(10, weight: .medium))
                        .foregroundStyle(Palette.ink2)
                }
            }
            .frame(width: 34, height: 34)
            .background(isCurrent ? Palette.accent.opacity(0.12) : Palette.panel, in: .rect(cornerRadius: 4))
            QueueRowText(
                title: info?.title, isPending: isPending,
                subtitle: info?.duration.map(PlaybackTimes.format) ?? "",
                isCurrent: isCurrent)
        }
        .padding(.vertical, 5)
        // Played tracks stay, dimmed (#98).
        .opacity(row.state == .played ? 0.45 : 1)
        .contentShape(.rect)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
        .accessibilityValue(row.state == .played ? "Played" : isCurrent ? "Now playing" : "")
    }
}

private struct QueueRowText: View {
    let title: String?
    /// Whether the title is still being looked up.
    let isPending: Bool
    let subtitle: String
    /// The album's current track, its title in the accent (#98).
    var isCurrent = false

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title ?? (isPending ? "Loading…" : "Unknown Track"))
                .font(.system(size: 13, weight: isCurrent ? .semibold : .regular))
                .foregroundStyle(title == nil ? Palette.ink3 : isCurrent ? Palette.accent : Palette.ink)
            Text(subtitle)
                .font(.system(size: 11.5))
                .foregroundStyle(Palette.ink2)
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
#endif
