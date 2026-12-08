#if os(macOS)
import BSidesKit
import SwiftUI
import os

/// The tabs under Now Playing's volume (frame `Mac · Shelf` → Inspector Tabs, #80): Up Next, the
/// playing track's lyrics, and about its album and artist.
enum InspectorTab: String, CaseIterable, Identifiable {
    case upNext, lyrics, about

    var id: Self { self }

    /// Up Next, or in a debug build the tab `-BSidesInspectorTab lyrics|about` names, for
    /// screenshots and for checking a run without a click.
    static var atLaunch: InspectorTab {
        #if DEBUG
            if let name = UserDefaults.standard.string(forKey: "BSidesInspectorTab"),
                let tab = InspectorTab(rawValue: name)
            {
                return tab
            }
        #endif
        return .upNext
    }

    var title: String {
        switch self {
        case .upNext: "Up Next"
        case .lyrics: "Lyrics"
        case .about: "About"
        }
    }
}

/// The tabs as the frame draws them: a white well with a hairline, a segment per tab in the mono
/// face in capitals, the chosen one filled in ink, as the shelf's sort chips (#104).
struct InspectorTabBar: View {
    @Binding var tab: InspectorTab

    var body: some View {
        HStack(spacing: 2) {
            ForEach(InspectorTab.allCases) { choice in
                let selected = choice == tab
                Button {
                    tab = choice
                } label: {
                    Text(choice.title.uppercased())
                        .font(Typeface.mono(9.5, weight: .semibold, relativeTo: nil))
                        .tracking(0.8)
                        .foregroundStyle(selected ? .white : Palette.ink2)
                        .frame(maxWidth: .infinity)
                        .frame(height: 22)
                        .background(selected ? Palette.ink : .clear, in: .rect(cornerRadius: 6))
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .accessibilityLabel(choice.title)
                .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
            }
        }
        .padding(3)
        .background(.white, in: .rect(cornerRadius: 9))
        .overlay {
            RoundedRectangle(cornerRadius: 9)
                .strokeBorder(Color(red: 0xE1 / 255, green: 0xE3 / 255, blue: 0xE7 / 255), lineWidth: 1)
        }
    }
}

// MARK: Lyrics

/// The playing track's lyrics from Plex (#80): synced ones in a box of their own that follows the
/// song, the current line in ink and the rest grey, a click on a line seeking there; plain ones
/// as text; "No Lyrics" when Plex has none.
struct LyricsPane: View {
    let playback: AppPlayback
    /// The track's rating key.
    let item: String

    @State private var lyrics: Lyrics?
    @State private var loaded = false

    var body: some View {
        Group {
            if !loaded {
                message("Loading…", detail: nil)
            } else if let lyrics, lyrics.isSynced {
                SyncedLyrics(lyrics: lyrics, player: playback.player)
            } else if let lyrics {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(lyrics.lines.enumerated()), id: \.offset) { _, line in
                        LyricLine(text: line.text, isCurrent: false, isPlain: true)
                    }
                }
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                message("No Lyrics", detail: "Plex has no lyrics for this track.")
            }
        }
        .task(id: item) {
            loaded = false
            lyrics = await playback.details?.lyrics(for: item)
            loaded = true
            #if DEBUG
                // What the tab shows, for checking a run without a screenshot; only an isolated
                // run, which never holds the owner's library, logs it (AGENTS.md → Running the app).
                guard StorageLocation.isIsolated else { return }
                let kind = lyrics.map { $0.isSynced ? "synced" : "plain" } ?? "none"
                Logger(subsystem: "com.silachev.bsides", category: "mac").notice(
                    "Lyrics: \(kind, privacy: .public), \(lyrics?.lines.count ?? 0) lines, first \(lyrics?.lines.first { !$0.text.isEmpty }?.text ?? "-", privacy: .public)")
            #endif
        }
    }

    private func message(_ title: String, detail: String?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Palette.ink2)
            if let detail {
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(Palette.ink3)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 6)
    }
}

/// Synced lyrics: a box of its own, so following the song scrolls only the lyrics and the cover
/// stays put. The current line comes to the box's middle as it changes.
private struct SyncedLyrics: View {
    let lyrics: Lyrics
    let player: Player

    var body: some View {
        let current = lyrics.currentLine(at: player.elapsed)
        ScrollViewReader { scroller in
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(lyrics.lines.enumerated()), id: \.offset) { index, line in
                        Button {
                            if let start = line.start { player.seek(to: start) }
                        } label: {
                            LyricLine(text: line.text, isCurrent: index == current)
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()
                        .accessibilityHint("Plays from this line")
                        .id(index)
                    }
                }
                .padding(.vertical, 120)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 340)
            .scrollIndicators(.never)
            // The lines fade out toward the box's edges.
            .mask {
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0), .init(color: .black, location: 0.15),
                        .init(color: .black, location: 0.85), .init(color: .clear, location: 1),
                    ],
                    startPoint: .top, endPoint: .bottom)
            }
            .onAppear { scroller.scrollTo(current ?? 0, anchor: .center) }
            .onChange(of: current) { _, line in
                withAnimation(.easeInOut(duration: 0.4)) { scroller.scrollTo(line ?? 0, anchor: .center) }
            }
        }
    }
}

private struct LyricLine: View {
    let text: String
    let isCurrent: Bool
    /// Plain lyrics have no current line: every line in ink, at regular weight.
    var isPlain = false

    var body: some View {
        // A pause between verses shows as a quiet note, so the gap reads as music, not a gap.
        Text(text.isEmpty ? "♪" : text)
            .font(.system(size: 15, weight: isCurrent ? .semibold : .regular))
            .foregroundStyle(text.isEmpty ? Palette.ink3 : isCurrent || isPlain ? Palette.ink : Palette.ink3)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
    }
}

// MARK: About

/// About the playing album and its artist (#80): what the library knows (year, label, genres)
/// and the summaries Plex keeps for each, from the library's cached details (#126), so they show
/// offline too.
struct AboutPane: View {
    let model: ConnectModel
    let playback: AppPlayback
    let library: LoadedLibrary

    @State private var albumSummary: String?
    @State private var artistSummary: String?
    @State private var loaded = false

    private var album: Album? {
        guard let track = playback.player.track else { return nil }
        return library.album(id: track.albumID, title: track.album, artist: track.artist)
    }

    var body: some View {
        let album = album
        let track = playback.player.track
        VStack(alignment: .leading, spacing: 16) {
            section(
                kicker: "Album",
                title: album?.title ?? track?.album ?? "",
                facts: album.map(facts) ?? "",
                summary: albumSummary,
                missing: "Plex has no notes about this album.")
            section(
                kicker: "Artist",
                title: album?.artistName ?? track?.artist ?? "",
                facts: "",
                summary: artistSummary,
                missing: "Plex has no notes about this artist.")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: [album?.id, album?.artistID]) {
            loaded = false
            albumSummary = nil
            artistSummary = nil
            if let id = album?.id { albumSummary = await summary(of: id) }
            if let id = album?.artistID { artistSummary = await summary(of: id) }
            loaded = true
            #if DEBUG
                guard StorageLocation.isIsolated else { return }
                Logger(subsystem: "com.silachev.bsides", category: "mac").notice(
                    "About: \(album?.title ?? "no album", privacy: .public), album notes \(albumSummary != nil), artist notes \(artistSummary != nil)")
            #endif
        }
    }

    /// An album's or artist's summary from the cached details (#126); asks the server directly
    /// only for one the cache doesn't hold, such as a track from outside the shown sections.
    private func summary(of id: String) async -> String? {
        if let details = await model.details(for: id) { return details.summary }
        return await playback.details?.summary(for: id)
    }

    /// "2014 · Lantern Records · Folk, Indie".
    private func facts(_ album: Album) -> String {
        [album.year.map(String.init), album.label, album.genres.isEmpty ? nil : album.genres.joined(separator: ", ")]
            .compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func section(kicker: String, title: String, facts: String, summary: String?, missing: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(kicker.uppercased())
                .font(Typeface.mono(9.5, weight: .semibold))
                .tracking(0.8)
                .foregroundStyle(Palette.ink2)
                .accessibilityAddTraits(.isHeader)
            if !title.isEmpty {
                Text(title)
                    .font(Typeface.display(20))
                    .foregroundStyle(Palette.ink)
            }
            if !facts.isEmpty {
                Text(facts.uppercased())
                    .font(Typeface.mono(10))
                    .foregroundStyle(Palette.ink2)
            }
            Text(summary ?? (loaded ? missing : "Loading…"))
                .font(.system(size: 13))
                .foregroundStyle(summary == nil ? Palette.ink3 : Palette.ink)
                .lineSpacing(3)
                .padding(.top, 4)
                .textSelection(.enabled)
        }
    }
}
#endif
