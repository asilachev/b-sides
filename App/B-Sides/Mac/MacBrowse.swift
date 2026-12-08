#if os(macOS)
import BSidesDemo
import BSidesKit
import SwiftUI
import os

/// Artists and Genres & more in the Mac's sidebar (#107, #126; frame `Mac · Shelf` → Side
/// Artists and Side Genres & styles): a list with counts beside a shelf of what's chosen. Both
/// come from the cached albums (`LibraryBrowse`), so they open offline and send nothing. An
/// artist's shelf has the artist's page above it (`ArtistHeader`); the tags group by genre and
/// style, mood, decade, label or collection (`TagGrouping`).
struct MacBrowseView: View {
    enum Kind {
        case artists, tags
    }

    let kind: Kind
    let model: ConnectModel
    let library: LoadedLibrary
    let browse: LibraryBrowse
    let covers: CoverStore
    let selection: ShelfSelection
    /// The artist's or the tag's id, kept by the window while the sidebar moves elsewhere.
    @Binding var chosen: String?

    @Environment(\.playback) private var playback
    /// How the tags group (#126), saved like the shelf's other choices.
    @AppStorage(TagGrouping.defaultsKey, store: StorageLocation.defaults) private var grouping: TagGrouping = .genres

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                if kind == .tags { groupingPicker }
                list
            }
            .frame(width: 240)
            Divider()
            shelf
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Palette.background)
        // The first entry until one is chosen, and again when the library loses the chosen one.
        .onChange(of: ids, initial: true) { _, ids in
            if chosen.map({ !ids.contains($0) }) ?? true { chosen = ids.first }
        }
        #if DEBUG
        .task {
            // `-BSidesGrouping moods|decades|labels|collections` in a debug build opens the
            // tags grouped that way, as the menu would (#126).
            if kind == .tags,
                let saved = UserDefaults.standard.string(forKey: "BSidesGrouping").flatMap(TagGrouping.init)
            {
                grouping = saved
            }
        }
        .onChange(of: chosen, initial: true) { _, chosen in
            Logger(subsystem: "com.silachev.bsides", category: "mac").notice(
                "Browse \(String(describing: kind), privacy: .public) \(grouping.rawValue, privacy: .public): \(rows.count) entries, chose \(chosen ?? "none", privacy: .public), \(albums.count) albums")
        }
        #endif
    }

    // MARK: The list

    private struct Row: Identifiable {
        let id: String
        let name: String
        let meta: String
    }

    private var rows: [Row] {
        switch kind {
        case .artists:
            browse.artists.map { Row(id: $0.id, name: $0.name, meta: Self.count($0.albumCount, "album")) }
        case .tags:
            grouping.kinds.flatMap { browse.tags[$0] ?? [] }.map(row)
        }
    }

    private func row(_ tag: LibraryTag) -> Row {
        Row(id: tag.id, name: tag.name, meta: Self.count(tag.albumCount, "album"))
    }

    private var ids: [String] { rows.map(\.id) }

    /// Genres & styles, Moods, Decades, Labels or Collections, as a pop-up over the list.
    private var groupingPicker: some View {
        Picker("Group by", selection: $grouping) {
            ForEach(TagGrouping.allCases) { grouping in
                Text(grouping.name).tag(grouping)
            }
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .fixedSize()
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.top, ShelfLayout.macHeaderTop)
        .padding(.bottom, 4)
        .help("Group the albums by genre, mood, decade, label or collection")
    }

    private var list: some View {
        List(selection: $chosen) {
            switch kind {
            case .artists:
                Section(Self.count(browse.artists.count, "artist")) {
                    ForEach(rows) { row in self.row(row) }
                }
            case .tags:
                ForEach(grouping.kinds, id: \.self) { kind in
                    let tags = browse.tags[kind] ?? []
                    Section(TagGrouping.sectionName(kind)) {
                        if tags.isEmpty {
                            Text(TagGrouping.emptyNote(kind))
                                .foregroundStyle(Palette.ink3)
                                .selectionDisabled()
                        }
                        ForEach(tags) { tag in row(row(tag)) }
                    }
                }
            }
        }
        .listStyle(.inset)
        .scrollContentBackground(.hidden)
        .background(Palette.background)
        .accessibilityLabel(kind == .artists ? "Artists" : grouping.name)
    }

    private func row(_ row: Row) -> some View {
        HStack(spacing: 8) {
            Text(row.name)
                .font(.system(size: 13))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
            Spacer(minLength: 4)
            Text(row.meta.uppercased())
                .font(Typeface.mono(9.5, weight: .medium))
                .tracking(0.8)
                .foregroundStyle(Palette.ink3)
        }
        .tag(row.id)
        .accessibilityElement(children: .combine)
    }

    // MARK: The shelf

    /// The chosen part of the library, in the shelf's own order.
    private var albums: [Album] {
        guard let chosen else { return [] }
        switch kind {
        case .artists:
            return LibraryBrowse.albums(library.albums, by: chosen)
        case .tags:
            guard let tag = browse.tag(id: chosen) else { return [] }
            return LibraryBrowse.albums(library.albums, tagged: tag)
        }
    }

    private var title: String {
        rows.first { $0.id == chosen }?.name ?? (kind == .artists ? "Artists" : grouping.name)
    }

    @ViewBuilder
    private var shelf: some View {
        let albums = albums
        if albums.isEmpty {
            ContentUnavailableView(
                kind == .artists ? "No artist chosen" : "Nothing chosen",
                systemImage: kind == .artists ? "music.microphone" : "tag",
                description: Text(kind == .artists ? "Choose an artist to see their albums." : "Choose one to see its albums."))
        } else {
            VStack(spacing: 0) {
                if kind == .artists, let artist = browse.artists.first(where: { $0.id == chosen }) {
                    ArtistHeader(
                        artist: artist, model: model, library: library, browse: browse, covers: covers,
                        choose: { chosen = $0 })
                }
                SortedShelf(
                    library: albums, covers: covers,
                    onPlay: playback.map { playback in
                        { album in Task { await playback.play(album: album.id, from: model) } }
                    },
                    selection: selection, title: title)
            }
            // A new choice is a new shelf, from its first album.
            .id(chosen)
        }
    }

    static func count(_ n: Int, _ noun: String) -> String {
        "\(n.formatted()) \(noun)\(n == 1 ? "" : "s")"
    }
}

// MARK: - Stations

/// Stations in the Mac's sidebar (#107; frame `Mac · Shelf` → Side Stations): the radio stations
/// Plex makes for the library's music sections, as tiles in the style of `01 Listen`. A click
/// plays one: the server picks its tracks, and they replace the queue.
///
/// Only the section stations are here: artist, genre and mood radio are left out until they're
/// known to work (docs/research.md → Plex API → Stations).
struct MacStationsView: View {
    let model: ConnectModel
    let library: LoadedLibrary
    let covers: CoverStore
    let stations: [PlexStation]

    @Environment(\.playback) private var playback
    /// The station that's being asked for, and the one that failed.
    @State private var starting: PlexStation.ID?
    @State private var failed: PlexStation.ID?

    private static let tileHeight = 112.0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(stations.count) STATIONS · MADE BY YOUR SERVER")
                        .font(Typeface.mono(9.5, weight: .medium))
                        .tracking(0.8)
                        .foregroundStyle(Palette.ink3)
                    Text("Stations")
                        .font(Typeface.display(42))
                        .tracking(-0.8)
                        .foregroundStyle(Palette.ink)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 240, maximum: 420), spacing: 14)], spacing: 14) {
                    ForEach(stations) { station in
                        tile(station)
                    }
                }
            }
            .padding(.horizontal, 28)
            .padding(.top, ShelfLayout.macHeaderTop)
            .padding(.bottom, 28)
        }
        .background(Palette.background)
        #if DEBUG
        .task(id: stations.count) {
            // `-BSidesPlayStation <n>` in a debug build plays the nth station (from 1) once the
            // view opens, as a click would: a run can't click from a script (#107).
            let number = UserDefaults.standard.integer(forKey: "BSidesPlayStation")
            guard number > 0, stations.indices.contains(number - 1) else { return }
            try? await Task.sleep(for: .seconds(1))
            play(stations[number - 1])
        }
        #endif
    }

    private func tile(_ station: PlexStation) -> some View {
        Button {
            play(station)
        } label: {
            ZStack(alignment: .bottomLeading) {
                sleeves(station)
                LinearGradient(
                    colors: [Palette.ink.opacity(0.25), Palette.ink.opacity(0.94)],
                    startPoint: .top, endPoint: .bottom)
                VStack(alignment: .leading, spacing: 4) {
                    Text(station.title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                    Text(meta(station))
                        .font(Typeface.mono(9, weight: .medium))
                        .tracking(0.8)
                        .foregroundStyle(.white.opacity(0.7))
                }
                .lineLimit(1)
                .padding(14)
                if starting == station.id {
                    ProgressView()
                        .controlSize(.small)
                        .tint(.white)
                        .padding(14)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                }
            }
            .frame(height: Self.tileHeight)
            .clipShape(.rect(cornerRadius: 14))
            .contentShape(.rect(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .disabled(starting != nil)
        .help("Play \(station.title)")
        .accessibilityLabel(station.title)
        .accessibilityHint("Plays the station")
    }

    private func meta(_ station: PlexStation) -> String {
        if starting == station.id { return "ASKING THE SERVER…" }
        if failed == station.id { return "COULDN'T START: TRY AGAIN" }
        return Self.blurb(station.title)
    }

    /// What each of the stations Plex makes plays, going by its name; another station gets "Radio".
    static func blurb(_ title: String) -> String {
        switch title {
        case "Library Radio": "ALL OF YOUR LIBRARY, SHUFFLED"
        case "Deep Cuts Radio": "WHAT YOU PLAY LEAST"
        case "Time Travel Radio": "ONE DECADE AT A TIME"
        case "Random Album Radio": "ONE ALBUM, THEN ANOTHER"
        default: "RADIO"
        }
    }

    /// Four covers side by side behind the shade, the same for a station every time.
    private func sleeves(_ station: PlexStation) -> some View {
        GeometryReader { proxy in
            let albums = LibraryBrowse.sleeves(for: station.key, in: library.albums, count: 4)
            let side = max(proxy.size.width / 4, proxy.size.height)
            HStack(spacing: 0) {
                ForEach(Array(albums.enumerated()), id: \.offset) { _, album in
                    InspectorCover(album: ShelfAlbum(album), covers: covers, size: side)
                        .frame(width: side, height: side)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .center)
            .clipped()
        }
        .background(Palette.ink)
    }

    private func play(_ station: PlexStation) {
        guard let playback, starting == nil else { return }
        starting = station.id
        failed = nil
        Task {
            do {
                try await playback.play(station: station, from: model)
            } catch {
                failed = station.id
                Logger(subsystem: "com.silachev.bsides", category: "mac")
                    .error("Couldn't start a station: \(PlexToken.redacting("\(error)"), privacy: .public)")
            }
            starting = nil
        }
    }
}

/// The library's stations, asked of the server once per library (#107). The demo has the four
/// a Plex server makes; a server without any, or one that can't be reached, has none, and the
/// sidebar leaves Stations out.
@MainActor
@Observable
final class MacStations {
    private(set) var stations: [PlexStation] = []
    private var loaded: Int?

    func load(model: ConnectModel, library: LoadedLibrary) async {
        guard loaded != model.libraryGeneration, let plex = model.library else { return }
        loaded = model.libraryGeneration
        let sections = library.isDemo
            ? [DemoPlexLibrary.musicSection]
            : (model.choice?.sections.map(\.key) ?? [])
        var found: [PlexStation] = []
        for section in sections {
            do {
                found += try await plex.stations(section: section)
            } catch {
                Logger(subsystem: "com.silachev.bsides", category: "mac")
                    .error("Couldn't list stations: \(PlexToken.redacting("\(error)"), privacy: .public)")
            }
        }
        stations = found
        #if DEBUG
            Logger(subsystem: "com.silachev.bsides", category: "mac").notice(
                "Stations: \(found.map(\.title).joined(separator: ", "), privacy: .public)")
        #endif
    }
}
#endif
