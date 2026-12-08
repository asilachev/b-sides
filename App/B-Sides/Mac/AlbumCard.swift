#if os(macOS)
import BSidesKit
import SwiftUI

/// The middle album's card over the Mac's shelf (frame `Mac · Album card (#151)`): Space on the
/// focused shelf opens it, as Space opens Quick Look on Finder's selection, and Space or Esc
/// closes it. ← and → roll the shelf under it and the card follows; Return plays the album.
///
/// A solid white card on a light scrim: it is content, so no Liquid Glass (docs/design.md →
/// Liquid Glass). A click on the scrim closes it too.
struct AlbumCardOverlay: View {
    let model: ConnectModel
    let library: LoadedLibrary
    let album: ShelfAlbum
    let covers: CoverStore
    let close: () -> Void

    /// How the card opens and closes: quick, as Quick Look's.
    static let animation = Animation.snappy(duration: 0.22)

    @Environment(\.playback) private var playback
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var tracks: AlbumTrackList = .loading
    @State private var tracksAlbum: String?

    var body: some View {
        GeometryReader { proxy in
            let size = AlbumCard.Size(room: proxy.size)
            ZStack {
                Color.black.opacity(0.16)
                    .contentShape(.rect)
                    .onTapGesture(perform: close)
                    .accessibilityHidden(true)
                AlbumCard(
                    album: album,
                    label: library.albums.first { $0.id == album.id }?.label,
                    tracks: tracksAlbum == album.id ? tracks : .loading,
                    currentTrack: playback?.player.queue.current?.item,
                    covers: covers,
                    size: size,
                    play: play(from:),
                    shuffle: shuffle,
                    close: close)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.96)))
        .task(id: album.id) {
            // Rolling past albums with the card open shouldn't ask the server for each one's
            // tracks; the cache's show at once when the roll stops.
            tracks = .loading
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            let id = album.id
            await AlbumTrackList.load(album: id, model: model) { list in
                tracks = list
                tracksAlbum = id
            }
        }
    }

    private func play(from track: String?) {
        guard let playback else { return }
        Task { await playback.play(album: album.id, from: model, startingAt: track) }
    }

    private func shuffle() {
        guard let playback else { return }
        let ids = tracks.tracks.map(\.id)
        Task { await playback.shuffle(album: album.id, tracks: ids, from: model) }
    }
}

/// The card itself: the cover large on the left; on the right a kicker with the tracks and the
/// length, the title in the display face, the artist, the year, genre, label and format, Play,
/// Shuffle and Download, then the whole track list with the playing track marked.
struct AlbumCard: View {
    let album: ShelfAlbum
    /// The record label, from the library cache.
    let label: String?
    let tracks: AlbumTrackList
    /// The track the player is on, to mark it.
    let currentTrack: String?
    let covers: CoverStore
    let size: Size
    /// Plays the album, from a track when one was clicked.
    let play: (String?) -> Void
    let shuffle: () -> Void
    let close: () -> Void
    /// Whether the track list scrolls; the offscreen render lays it out flat, since
    /// `ImageRenderer` draws no scroll view's content.
    var scrolls = true

    /// The card's size for the room it has: as large as fits, up to 820 × 520 pt, with the cover
    /// as tall as the card's inside and the column beside it at least 330 pt wide.
    struct Size: Equatable {
        static let padding = 28.0
        static let gap = 28.0
        static let column = (min: 330.0, max: 400.0)

        let width: Double
        let height: Double
        let cover: Double

        init(room: CGSize) {
            let height = min(max(room.height - 64, 360), 520)
            let widthRoom = max(room.width - 64, 560)
            let cover = max(min(height - 2 * Self.padding, widthRoom - 2 * Self.padding - Self.gap - Self.column.min), 200)
            let column = min(max(widthRoom - 2 * Self.padding - Self.gap - cover, Self.column.min), Self.column.max)
            self.cover = cover
            self.height = height
            width = 2 * Self.padding + cover + Self.gap + column
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: Size.gap) {
            InspectorCover(album: album, covers: covers, size: size.cover)
                .frame(width: size.cover, height: size.cover)
                .overlay { Rectangle().strokeBorder(.black.opacity(0.1), lineWidth: 1) }
                .shadow(color: .black.opacity(0.18), radius: 14, y: 8)
            VStack(alignment: .leading, spacing: 0) {
                head
                buttons
                    .padding(.top, 18)
                Rectangle()
                    .fill(Palette.ink.opacity(0.9))
                    .frame(height: 1.5)
                    .padding(.top, 18)
                trackList
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(Size.padding)
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .clipped()
        .background {
            // The shadow on the card's shape only, not on every text and button in it.
            RoundedRectangle(cornerRadius: 18)
                .fill(.white)
                .shadow(color: .black.opacity(0.22), radius: 40, y: 20)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 18).strokeBorder(.black.opacity(0.08), lineWidth: 1)
        }
        .overlay(alignment: .topTrailing) { closeButton }
        .environment(\.colorScheme, .light)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Album card")
        .accessibilityIdentifier("albumCard")
    }

    private var head: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(kicker)
                .font(Typeface.mono(9.5, weight: .medium))
                .tracking(0.8)
                .foregroundStyle(Palette.ink3)
                .padding(.trailing, 30)
            Text(album.title)
                .font(Typeface.display(36))
                .tracking(-0.8)
                .foregroundStyle(Palette.ink)
                .lineLimit(2)
                .accessibilityIdentifier("albumCard.title")
            Text(album.artist.uppercased())
                .font(Typeface.mono(11, weight: .medium))
                .tracking(0.8)
                .foregroundStyle(Palette.ink2)
                .lineLimit(1)
            if !meta.isEmpty {
                Text(meta)
                    .font(Typeface.mono(9.5, weight: .medium))
                    .tracking(0.8)
                    .foregroundStyle(Palette.ink3)
                    .lineLimit(2)
                    .padding(.top, 2)
            }
        }
        .textSelection(.enabled)
    }

    /// "ALBUM · 12 TRACKS · 48 MIN", from the tracks once they're in.
    private var kicker: String {
        let list = tracks.tracks
        if list.isEmpty {
            return ["ALBUM", album.trackCount.map { $0 == 1 ? "1 TRACK" : "\($0) TRACKS" }]
                .compactMap(\.self).joined(separator: " · ")
        }
        return "ALBUM · " + AlbumCardFacts.length(of: list)
    }

    private var meta: String {
        AlbumCardFacts.meta(year: album.year, genre: album.genre, label: label, tracks: tracks.tracks)
    }

    private var buttons: some View {
        HStack(spacing: 10) {
            Button {
                play(nil)
            } label: {
                Label("Play", systemImage: "play.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18)
                    .frame(height: 32)
                    .background(Palette.ink, in: .capsule)
                    .contentShape(.capsule)
            }
            .help("Play (Return)")
            Button(action: shuffle) {
                Label("Shuffle", systemImage: "shuffle")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                    .padding(.horizontal, 16)
                    .frame(height: 32)
                    .background(Palette.panel, in: .capsule)
                    .contentShape(.capsule)
            }
            .help("Shuffle the album")
            // Download for offline (#23, #147).
            AlbumDownloadButton(album: album, size: 28)
            Spacer(minLength: 0)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var trackList: some View {
        switch tracks {
        case .loading:
            ProgressView()
                .controlSize(.small)
                .frame(maxWidth: .infinity)
                .padding(.top, 24)
        case .notCached:
            Text("Offline. This album’s tracks aren’t in the library cache yet; they show once the server can be reached.")
                .font(.callout)
                .foregroundStyle(Palette.ink2)
                .padding(.top, 14)
        case .loaded(let list, let offline):
            let rows = VStack(alignment: .leading, spacing: 0) {
                if offline {
                    Text("OFFLINE — FROM THE LIBRARY CACHE")
                        .font(Typeface.mono(9.5, weight: .medium))
                        .tracking(0.8)
                        .foregroundStyle(Palette.ink3)
                        .padding(.top, 10)
                }
                ForEach(AlbumCardFacts.discs(list)) { disc in
                    if let number = disc.number {
                        Text("DISC \(number)")
                            .font(Typeface.mono(9.5, weight: .medium))
                            .tracking(0.8)
                            .foregroundStyle(Palette.ink3)
                            .padding(.top, 14)
                            .padding(.bottom, 4)
                    }
                    ForEach(disc.tracks) { track in
                        AlbumCardTrackRow(
                            track: track,
                            showsArtist: track.artistName.map { $0 != album.artist } ?? false,
                            isCurrent: track.id == currentTrack,
                            play: { play(track.id) })
                    }
                }
            }
            .padding(.vertical, 4)
            if scrolls {
                ScrollView { rows }
            } else {
                rows.frame(maxHeight: .infinity, alignment: .top).clipped()
            }
        }
    }

    private var closeButton: some View {
        Button(action: close) {
            Image(systemName: "xmark")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(Palette.ink2)
                .frame(width: 24, height: 24)
                .background(Palette.panel, in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        // Esc closes the card, wherever the focus is; Space does through the Controls menu.
        .keyboardShortcut(.cancelAction)
        .help("Close (Space or Esc)")
        .accessibilityLabel("Close")
        .padding(14)
    }
}

/// A track on the card: its number, or a speaker in ink for the one playing; the title, and the
/// artist on a compilation; the length. A click plays the album from it.
private struct AlbumCardTrackRow: View {
    let track: Track
    let showsArtist: Bool
    let isCurrent: Bool
    let play: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: play) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Group {
                    if isCurrent {
                        Image(systemName: "speaker.wave.2.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(Palette.ink)
                    } else {
                        Text(track.trackNumber.map(String.init) ?? "")
                            .font(Typeface.mono(10, weight: .medium))
                            .foregroundStyle(Palette.ink3)
                    }
                }
                .frame(width: 20, alignment: .trailing)
                VStack(alignment: .leading, spacing: 1) {
                    Text(track.title)
                        .font(.system(size: 13, weight: isCurrent ? .semibold : .regular))
                        .foregroundStyle(Palette.ink)
                    if showsArtist, let artist = track.artistName {
                        Text(artist)
                            .font(.system(size: 11))
                            .foregroundStyle(Palette.ink2)
                    }
                }
                .lineLimit(1)
                Spacer(minLength: 8)
                if let duration = track.duration {
                    Text(Duration.seconds(duration).formatted(.time(pattern: .minuteSecond)))
                        .font(Typeface.mono(10))
                        .foregroundStyle(Palette.ink2)
                }
            }
            .padding(.vertical, 7)
            .padding(.horizontal, 8)
            .background(isHovered || isCurrent ? Palette.background : .clear, in: .rect(cornerRadius: 6))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityLabel(isCurrent ? "\(track.title), playing" : "Play \(track.title)")
    }
}
#endif
