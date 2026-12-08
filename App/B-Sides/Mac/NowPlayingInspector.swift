#if os(macOS)
import BSidesKit
import SwiftUI
import os

/// The inspector's Now Playing pane (frame `Mac · Shelf` → Inspector, #70), compact since #193:
/// the owner found that "controls are taking way too many space and overall songs liks takes 2/5
/// of the height". The controls sit in a fixed band at the top and the album's songs fill the
/// rest, scrolling on their own, so they get most of the height.
///
/// - The playing album's cover, small, beside the track's title, its artist · album, and under
///   them the track's format badge and its rating (#78; moved up from under the cover: "flac,
///   direct, starts could be moved up, below album title"). A click on the cover or the title
///   goes back to the album on the shelf (#86).
/// - The seekprint (#79) with elapsed and remaining time either side of it on one line.
/// - One transport row: shuffle, previous, play or pause, next and repeat (#77), then the volume.
/// - The tabs (#80): the album's songs, the track's lyrics, and about its album and artist.
struct NowPlayingInspector: View {
    let model: ConnectModel
    let playback: AppPlayback
    let library: LoadedLibrary
    let covers: CoverStore

    @Environment(\.goToPlaying) private var goToPlaying
    /// Tracks, Lyrics or About (#80); Tracks at first.
    @State private var tab = InspectorTab.atLaunch

    /// The cover's side beside the title: small, so the songs keep most of the height (#193).
    private let coverSize = 88.0

    private var player: Player { playback.player }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            controls
                .padding(.horizontal, 20)
                .padding(.bottom, 10)
            ScrollViewReader { scroller in
                ScrollView {
                    Group {
                        switch tab {
                        case .tracks:
                            AlbumTracksList(model: model, playback: playback)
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
                // The album's current track comes into view when it changes, scrolling no more
                // than it must (#98).
                .onChange(of: NowPlayingList(player.queue).current?.id) { _, id in
                    guard let id, tab == .tracks else { return }
                    withAnimation(.easeInOut(duration: 0.3)) { scroller.scrollTo(id) }
                }
                #if DEBUG
                // How much of the inspector the songs get, for checking a run without a
                // screenshot (#193): the list runs to the inspector's bottom, so its share is
                // its height over where it ends. Once per whole percent, so a resize stays quiet
                // (#188).
                .onGeometryChange(for: ListShare.self) { ListShare($0.frame(in: .named(MacInspector.space))) } action: { share in
                    guard share.frame.maxY > 0 else { return }
                    let frame = share.frame
                    Logger(subsystem: "com.silachev.bsides", category: "mac").notice(
                        "Now Playing layout: list from y \(Int(frame.minY), privacy: .public), \(Int(frame.height), privacy: .public) of \(Int(frame.maxY), privacy: .public) pt high, \(share.percent, privacy: .public)% of the inspector")
                }
                #endif
            }
        }
    }

    #if DEBUG
    /// The list's frame in the inspector, equal to another at the same whole percent of the
    /// inspector's height, for the debug log (#193).
    nonisolated private struct ListShare: Equatable {
        let frame: CGRect

        init(_ frame: CGRect) { self.frame = frame }

        var percent: Int {
            frame.maxY > 0 ? Int((frame.height / frame.maxY * 100).rounded()) : 0
        }

        static func == (a: Self, b: Self) -> Bool { a.percent == b.percent }
    }
    #endif

    /// The fixed band above the list (#193).
    private var controls: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                goToAlbum {
                    InspectorCover(album: album, covers: covers, size: coverSize)
                        .frame(width: coverSize, height: coverSize)
                        .shadow(color: .black.opacity(0.14), radius: 6, y: 3)
                }
                // Now Playing's menu: back to the album, and the playing album's download
                // (#150).
                .contextMenu { albumMenu }
                titleBlock
            }
            PlaybackScrubber(playback: playback, height: 26, timesBeside: true)
            transport
            InspectorTabBar(tab: $tab)
                .padding(.top, 2)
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
                    .font(Typeface.display(22))
                    .tracking(-0.4)
                    .foregroundStyle(Palette.ink)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            .contextMenu { albumMenu }
            Group {
                if let track = player.track {
                    Text([track.artist, track.album].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.system(size: 13))
                        .foregroundStyle(Palette.ink2)
                        .lineLimit(2)
                }
                if let item = player.track?.item {
                    TrackDetailsRow(playback: playback, item: item)
                        .padding(.top, 4)
                }
                if let error = player.error {
                    Text(error.description)
                        .font(.callout)
                        .foregroundStyle(Palette.ink2)
                        .lineLimit(3)
                        .padding(.top, 2)
                }
            }
            .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// One slim row (#193): shuffle, previous, play or pause in a small black circle, next and
    /// repeat (#77), then the volume in the rest of the row instead of a row of its own.
    private var transport: some View {
        HStack(spacing: 0) {
            ShuffleButton(player: player, size: 12)
            trackButtons
                .padding(.horizontal, 6)
            RepeatButton(player: player, size: 12)
            Spacer(minLength: 14)
            VolumeSlider(playback: playback)
        }
        .frame(height: 32)
    }

    private var trackButtons: some View {
        let hasTrack = playback.hasTrack
        return HStack(spacing: 14) {
            Button("Previous", systemImage: "backward.fill") { Task { await playback.previous() } }
                .font(.system(size: 15))
                .disabled(!hasTrack)
            Button {
                Task { await player.togglePlayPause() }
            } label: {
                Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(.white)
                    .frame(width: 32, height: 32)
                    .background(Palette.ink, in: .circle)
            }
            .accessibilityLabel(playback.isPlaying ? "Pause" : "Play")
            .disabled(!hasTrack)
            Button("Next", systemImage: "forward.fill") { Task { await playback.next() } }
                .font(.system(size: 15))
                .disabled(!hasTrack)
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .foregroundStyle(Palette.ink)
    }
}

/// The volume (frame → Volume), the player's own, between a quiet and a loud speaker, at the end
/// of the transport's row (#193). The Controls menu moves it a step with ⌘↑ and ⌘↓.
private struct VolumeSlider: View {
    let playback: AppPlayback

    var body: some View {
        HStack(spacing: 6) {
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
        .font(.system(size: 10))
        .foregroundStyle(Palette.ink3)
    }
}

/// The songs of the playing album (frame → Inspector Queue; docs/design.md → On the Mac): the
/// whole album, every track in order, the played ones dimmed and the current one marked (#98;
/// `NowPlayingList` in BSidesKit), then a total row. What the user queued isn't shown (#193). A click plays
/// any track; the menu of one still to come also removes it or moves it up or down, and a drag
/// reorders it (#81; `PlayQueue.move`).
private struct AlbumTracksList: View {
    let model: ConnectModel
    let playback: AppPlayback

    /// The rows' titles, from the tracks the app listed.
    @State private var infos: [String: TrackInfo] = [:]
    /// The tracks looked up so far: one still missing from `infos` is unknown, not loading.
    @State private var lookedUp: Set<String> = []
    /// The row a dragged row hovers over, which shows where it will land (#81).
    @State private var dropTarget: UUID?

    private var player: Player { playback.player }

    var body: some View {
        let list = NowPlayingList(player.queue)
        VStack(alignment: .leading, spacing: 2) {
            if list.rows.isEmpty {
                Text("Play an album from the shelf.")
                    .font(.callout)
                    .foregroundStyle(Palette.ink2)
                    .padding(.vertical, 6)
            } else {
                // The whole album, every track in order (#98): the played ones dimmed, the
                // current one marked, any of them a click away. No header: the title above names
                // the album ("from Dummy? Why?", #193).
                ForEach(list.rows) { row in
                    rowButton(row, movable: list.rest) {
                        SourceRow(row: row, info: infos[row.item], isPending: !lookedUp.contains(row.item))
                    }
                    .id(row.id)
                }
                totalRow(list)
            }
        }
        // Again once the restored track arrives at launch: its album names the rest (#70).
        .task(id: Lookup(items: list.items, album: player.track?.albumID)) {
            infos = await playback.catalog.infos(
                for: list.items, learningAlbum: player.track?.albumID, from: model.library)
            lookedUp = Set(list.items)
            #if DEBUG
                // What the list shows, for checking a run without a screenshot. Only an isolated
                // run, which never holds the owner's library, logs titles (AGENTS.md → Running the
                // app, #74).
                guard StorageLocation.isIsolated else { return }
                let titles = list.items.map { infos[$0]?.title ?? "?" }.joined(separator: ", ")
                Logger(subsystem: "com.silachev.bsides", category: "mac").notice(
                    "Now Playing list: \(list.rows.count) from \(player.track?.album ?? "-", privacy: .public) (\(list.rows.filter { $0.state == .played }.count) played, current \(list.current.map { String($0.position) } ?? "none", privacy: .public); \(player.queue.upNext.count) queued, not shown), total \(NowPlayingList.total(songs: list.rows.count, seconds: list.items.compactMap { infos[$0]?.duration }.reduce(0, +)).text, privacy: .public): \(titles, privacy: .public)")
            #endif
        }
    }

    private struct Lookup: Hashable {
        var items: [String]
        var album: String?
    }

    /// The total row under the last song, over a hairline (#193): "11 SONGS" on the left and
    /// "49 MIN" on the right, the lengths the library knows added up.
    private func totalRow(_ list: NowPlayingList) -> some View {
        let seconds = list.items.compactMap { infos[$0]?.duration }.reduce(0, +)
        let total = NowPlayingList.total(songs: list.rows.count, seconds: seconds)
        return VStack(alignment: .leading, spacing: 0) {
            Rectangle()
                .fill(Palette.ink3.opacity(0.35))
                .frame(height: 1)
            HStack {
                Text(total.count.uppercased())
                Spacer(minLength: 8)
                if let length = total.length {
                    Text(length.uppercased())
                }
            }
            .font(Typeface.mono(9.5, weight: .semibold))
            .tracking(0.8)
            .foregroundStyle(Palette.ink2)
            .lineLimit(1)
            .padding(.top, 8)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(total.text)
        }
        .padding(.top, 6)
    }

    /// A row: a click plays it. One still to come can be dragged onto another of `movable`, the
    /// rows still to come, to take its place, and its menu moves it a row up or down too.
    private func rowButton(
        _ row: NowPlayingList.Row, movable: [NowPlayingList.Row], @ViewBuilder label: () -> some View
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

/// Dragging rows to reorder the album's songs still to come (#81): a row still to come drags its
/// entry's id, and another takes the drop, shaded while the drag hovers over it.
private struct QueueRowDrag: ViewModifier {
    let row: NowPlayingList.Row
    let isMovable: Bool
    /// The rows a drop here may come from: the rows still to come.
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

/// A track of the album: its number in a well, title and length (frame → Ins Queue Row with Ins
/// Queue Num); dimmed once played, and a speaker in the accent for the current one (#98).
private struct SourceRow: View {
    let row: NowPlayingList.Row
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
