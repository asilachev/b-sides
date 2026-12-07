#if os(macOS)
import BSidesKit
import SwiftUI

/// The inspector beside the Mac's shelf (frame `Mac · Shelf` → Inspector, #22): the album in the
/// middle, with its cover, title, artist, year, genre and label, a Play button and its tracks.
///
/// The frame draws the inspector as Now Playing, with the transport and the queue; until
/// playback is in the app (#43) it shows the album the shelf has in the middle, which is what a
/// click on Play would start.
struct AlbumInspector: View {
    let model: ConnectModel
    let library: LoadedLibrary
    let album: ShelfAlbum?
    let covers: CoverStore

    var body: some View {
        Group {
            if let album {
                AlbumDetails(model: model, album: album, details: library.albums.first { $0.id == album.id }, covers: covers)
                    .id(album.id)
            } else {
                ContentUnavailableView("No Album", systemImage: "square.stack", description: Text("The library is empty."))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Palette.background)
        .environment(\.colorScheme, .light)
    }
}

private struct AlbumDetails: View {
    let model: ConnectModel
    let album: ShelfAlbum
    /// The album as the library cache has it, for its label.
    let details: Album?
    let covers: CoverStore

    @Environment(Playback.self) private var playback
    @Environment(\.displayScale) private var displayScale
    @State private var tracks: TrackList = .loading

    enum TrackList: Equatable {
        case loading
        case loaded([Track])
        case unavailable
    }

    private let coverSize = 300.0

    var body: some View {
        let pixels = Int((coverSize * displayScale).rounded())
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                cover(pixels: pixels)
                VStack(alignment: .leading, spacing: 3) {
                    Text(album.title)
                        .font(Typeface.display(28))
                        .tracking(-0.6)
                        .foregroundStyle(Palette.ink)
                        .lineLimit(2)
                    Text(album.artist)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Palette.accent)
                    if !meta.isEmpty {
                        Text(meta)
                            .font(Typeface.mono(9.5, weight: .medium))
                            .tracking(0.8)
                            .foregroundStyle(Palette.ink2)
                            .padding(.top, 3)
                    }
                }
                .textSelection(.enabled)
                Button {
                    guard case .loaded(let list) = tracks else { return }
                    Task { await playback.play(list.map(\.id)) }
                } label: {
                    Label("Play", systemImage: "play.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(!playback.canPlay || !hasTracks)
                trackList
            }
            .padding(20)
        }
        .task(id: CoverStore.Key(album, pixels: pixels)) {
            await covers.load(album, pixels: pixels)
        }
        .task {
            // Rolling past albums shouldn't ask the server for each one's tracks.
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
            tracks = await loadTracks()
        }
    }

    private var hasTracks: Bool {
        if case .loaded(let list) = tracks { !list.isEmpty } else { false }
    }

    /// "1994 · TRIP-HOP · GO! BEAT", leaving out what the album doesn't have.
    private var meta: String {
        var parts: [String] = []
        if let year = album.year { parts.append(String(year)) }
        if let genre = album.genre { parts.append(genre.uppercased()) }
        if let label = details?.label, !label.isEmpty { parts.append(label.uppercased()) }
        return parts.joined(separator: " · ")
    }

    private func cover(pixels: Int) -> some View {
        let dressed = covers.dressed(album)
        return ZStack {
            dressed.spine.color
            if let image = covers.image(album, pixels: pixels) {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .interpolation(.high)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .frame(maxWidth: coverSize)
        .overlay { Rectangle().strokeBorder(.black.opacity(0.1), lineWidth: 1) }
        .shadow(color: .black.opacity(0.12), radius: 10, y: 6)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var trackList: some View {
        switch tracks {
        case .loading:
            ProgressView()
                .controlSize(.small)
                .frame(maxWidth: .infinity)
                .padding(.top, 8)
        case .unavailable:
            Text("The tracks show once the server can be reached.")
                .font(.callout)
                .foregroundStyle(Palette.ink2)
        case .loaded(let list):
            VStack(spacing: 0) {
                ForEach(list) { track in
                    TrackRow(track: track, showsArtist: track.artistName.map { $0 != album.artist } ?? false)
                    Divider().opacity(0.5)
                }
            }
        }
    }

    private func loadTracks() async -> TrackList {
        guard let library = model.library else { return .unavailable }
        do {
            return .loaded(try await library.tracks(album: album.id).map(Track.init))
        } catch {
            return .unavailable
        }
    }
}

private struct TrackRow: View {
    let track: Track
    /// A compilation's track by another artist names them.
    let showsArtist: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(track.trackNumber.map(String.init) ?? "")
                .font(Typeface.mono(10, weight: .medium))
                .foregroundStyle(Palette.ink3)
                .frame(width: 20, alignment: .trailing)
            VStack(alignment: .leading, spacing: 1) {
                Text(track.title)
                    .font(.system(size: 13))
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
    }
}
#endif
