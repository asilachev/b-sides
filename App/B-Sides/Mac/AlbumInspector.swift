#if os(macOS)
import BSidesKit
import SwiftUI

/// The inspector's album pane (#22): the album in the middle of the shelf, with its cover, title,
/// artist, year, genre and label, a Play button and its tracks. It's what Play and Space start;
/// a click on a track plays the album from there. `MacInspector` shows it, or Now Playing (#70).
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

    @Environment(\.playback) private var playback
    @State private var tracks: AlbumTrackList = .loading

    private let coverSize = 300.0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                InspectorCover(album: album, covers: covers, size: coverSize)
                    .overlay { Rectangle().strokeBorder(.black.opacity(0.1), lineWidth: 1) }
                    .shadow(color: .black.opacity(0.12), radius: 10, y: 6)
                VStack(alignment: .leading, spacing: 3) {
                    Text(album.title)
                        .font(Typeface.display(28))
                        .tracking(-0.6)
                        .foregroundStyle(Palette.ink)
                        .lineLimit(2)
                    // In grey, in the mono face in capitals, as under the shelf (#102).
                    Text(album.artist.uppercased())
                        .font(Typeface.mono(10, weight: .medium))
                        .tracking(0.8)
                        .foregroundStyle(Palette.ink2)
                    if !meta.isEmpty {
                        Text(meta)
                            .font(Typeface.mono(9.5, weight: .medium))
                            .tracking(0.8)
                            .foregroundStyle(Palette.ink2)
                            .padding(.top, 3)
                    }
                }
                .textSelection(.enabled)
                HStack(spacing: 10) {
                    Button {
                        play(from: nil)
                    } label: {
                        Label("Play", systemImage: "play.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(playback == nil || !hasTracks)
                    // Download for offline (#23).
                    AlbumDownloadButton(album: album, size: 28)
                }
                trackList
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 20)
        }
        .task {
            // Rolling past albums shouldn't ask the server for each one's tracks.
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
            await AlbumTrackList.load(album: album.id, model: model) { tracks = $0 }
        }
    }

    private var hasTracks: Bool {
        if case .loaded(let list, _) = tracks { !list.isEmpty } else { false }
    }

    /// "1994 · TRIP-HOP · GO! BEAT", leaving out what the album doesn't have.
    private var meta: String {
        var parts: [String] = []
        if let year = album.year { parts.append(String(year)) }
        if let genre = album.genre { parts.append(genre.uppercased()) }
        if let label = details?.label, !label.isEmpty { parts.append(label.uppercased()) }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private var trackList: some View {
        switch tracks {
        case .loading:
            ProgressView()
                .controlSize(.small)
                .frame(maxWidth: .infinity)
                .padding(.top, 8)
        case .notCached:
            Text("Offline. This album’s tracks aren’t in the library cache yet; they show once the server can be reached.")
                .font(.callout)
                .foregroundStyle(Palette.ink2)
        case .loaded(let list, let offline):
            if offline {
                // Quiet, like the meta line: the tracks still play once the server is back (#69).
                Text("OFFLINE — FROM THE LIBRARY CACHE")
                    .font(Typeface.mono(9.5, weight: .medium))
                    .tracking(0.8)
                    .foregroundStyle(Palette.ink2)
            }
            VStack(spacing: 0) {
                ForEach(list) { track in
                    // A click plays the album from this track (#22).
                    Button {
                        play(from: track.id)
                    } label: {
                        TrackRow(
                            track: track,
                            showsArtist: track.artistName.map { $0 != album.artist } ?? false,
                            isCurrent: playback?.player.queue.current?.item == track.id)
                    }
                    .buttonStyle(.plain)
                    .disabled(playback == nil)
                    .accessibilityLabel("Play \(track.title)")
                    Divider().opacity(0.5)
                }
            }
        }
    }

    /// Plays the album, from `track` when one was clicked.
    private func play(from track: String?) {
        guard let playback else { return }
        Task { await playback.play(album: album.id, from: model, startingAt: track) }
    }

}

/// An album's tracks as the inspector's Album pane and the album card list them (#22, #151).
enum AlbumTrackList: Equatable {
    case loading
    /// `offline`: the server couldn't be reached, so these are the library cache's (#69).
    case loaded([Track], offline: Bool)
    /// The server couldn't be reached and the cache has no tracks for the album yet.
    case notCached

    var tracks: [Track] {
        if case .loaded(let list, _) = self { list } else { [] }
    }

    /// The cached tracks straight away, then the server's (#69). Offline, the cached ones stay,
    /// marked as such. Stops when its task is cancelled, as when the album changes.
    static func load(album: String, model: ConnectModel, update: (AlbumTrackList) -> Void) async {
        var shown = AlbumTrackList.loading
        if let cached = await model.cachedTracks(album: album) {
            shown = .loaded(cached, offline: false)
            update(shown)
        }
        do {
            let listed = try await model.tracks(album: album)
            guard !Task.isCancelled else { return }
            update(.loaded(listed.tracks, offline: listed.isOffline))
        } catch {
            guard !Task.isCancelled else { return }
            if case .loaded(let cached, _) = shown {
                update(.loaded(cached, offline: true))
            } else {
                update(.notCached)
            }
        }
    }
}

private struct TrackRow: View {
    let track: Track
    /// A compilation's track by another artist names them.
    let showsArtist: Bool
    /// The track the player is on: its number turns into a speaker in the accent colour.
    let isCurrent: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Group {
                if isCurrent {
                    Image(systemName: "speaker.wave.2.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(Palette.accent)
                } else {
                    Text(track.trackNumber.map(String.init) ?? "")
                        .font(Typeface.mono(10, weight: .medium))
                        .foregroundStyle(Palette.ink3)
                }
            }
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
        .contentShape(.rect)
    }
}
#endif
