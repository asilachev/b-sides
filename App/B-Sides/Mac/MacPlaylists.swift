#if os(macOS)
import BSidesKit
import SwiftUI
import os

// Playlists on the Mac (#127; frame `Mac · Shelf` → Side Head PLAYLISTS): the sidebar's section
// lists the user's smart playlists, then the server's own; a page lists a playlist's tracks with
// Play; a sheet edits a smart playlist's rules. Plex's playlists are only read and played.

/// What the sidebar's Playlists section asks the window to do: open the editor, rename, delete.
@MainActor
@Observable
final class PlaylistEditing {
    /// The smart playlist in the editor sheet, new or saved.
    struct Draft: Identifiable {
        var playlist: SmartPlaylist
        let isNew: Bool
        var id: SmartPlaylist.ID { playlist.id }
    }

    var draft: Draft?
    var renaming: SmartPlaylist?
    var renameText = ""
    var deleting: SmartPlaylist?

    func create() {
        draft = Draft(playlist: SmartPlaylist(name: ""), isNew: true)
    }

    func edit(_ playlist: SmartPlaylist) {
        draft = Draft(playlist: playlist, isNew: false)
    }

    func rename(_ playlist: SmartPlaylist) {
        renameText = playlist.name
        renaming = playlist
    }
}

// MARK: - Sidebar

/// The rows of the sidebar's Playlists section: smart playlists tagged SMART as the frame draws
/// them, then the server's, tagged PLEX.
struct MacPlaylistRows: View {
    let playlists: PlaylistLibrary
    let editing: PlaylistEditing

    var body: some View {
        if !playlists.canSave {
            Text("Smart playlists can't be saved on this Mac right now")
                .font(.caption)
                .foregroundStyle(.secondary)
                .selectionDisabled()
                .help("The playlists file couldn't be opened, or a newer B-Sides wrote it. It's left as it is.")
        } else if playlists.smart.isEmpty && playlists.plex.isEmpty {
            Button("New Smart Playlist…", systemImage: "plus") { editing.create() }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .selectionDisabled()
                .help("Make a playlist from rules, such as a genre or the albums added lately")
        }
        ForEach(playlists.smart) { playlist in
            row(playlist.name, systemImage: "gearshape", meta: "SMART")
                .tag(SidebarItem.smart(playlist.id))
                .contextMenu {
                    Group {
                        Button("Edit Rules…") { editing.edit(playlist) }
                        Button("Rename…") { editing.rename(playlist) }
                        Divider()
                        Button("Delete…", role: .destructive) { editing.deleting = playlist }
                    }
                    .disabled(!playlists.canSave)
                }
        }
        ForEach(playlists.plex) { playlist in
            row(playlist.title, systemImage: playlist.isSmart ? "gearshape" : "music.note.list",
                meta: playlist.isSmart ? "PLEX · SMART" : "PLEX")
                .tag(SidebarItem.plex(playlist.ratingKey))
                .help("A playlist on your server. B-Sides plays it but doesn't change it.")
        }
    }

    private func row(_ name: String, systemImage: String, meta: String) -> some View {
        HStack(spacing: 6) {
            Label(name, systemImage: systemImage)
                .lineLimit(1)
            Spacer(minLength: 4)
            Text(meta)
                .font(Typeface.mono(9.5, weight: .medium))
                .tracking(0.8)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The section's header, with the button that makes a smart playlist.
struct MacPlaylistsHeader: View {
    let playlists: PlaylistLibrary
    let editing: PlaylistEditing

    var body: some View {
        HStack {
            Text("Playlists")
            Spacer()
            Button("New Smart Playlist", systemImage: "plus") { editing.create() }
                .labelStyle(.iconOnly)
                .buttonStyle(.plain)
                .help("New Smart Playlist…")
                .disabled(!playlists.canSave)
        }
    }
}

/// The editor sheet, the rename prompt and the delete confirmation, on the window.
struct PlaylistSheets: ViewModifier {
    let playlists: PlaylistLibrary
    @Bindable var editing: PlaylistEditing
    let suggestions: SmartSuggestions
    /// Shows a playlist in the main area, such as the one just made.
    let show: (SmartPlaylist.ID) -> Void

    func body(content: Content) -> some View {
        content
            .sheet(item: $editing.draft) { draft in
                SmartPlaylistEditor(
                    draft: draft, playlists: playlists, suggestions: suggestions,
                    save: { playlist in
                        playlists.save(playlist)
                        editing.draft = nil
                        show(playlist.id)
                    },
                    cancel: { editing.draft = nil })
            }
            .alert(
                "Rename Playlist",
                isPresented: Binding(get: { editing.renaming != nil }, set: { if !$0 { editing.renaming = nil } })
            ) {
                TextField("Name", text: $editing.renameText)
                Button("Rename") {
                    if let playlist = editing.renaming { playlists.rename(playlist.id, to: editing.renameText) }
                    editing.renaming = nil
                }
                Button("Cancel", role: .cancel) { editing.renaming = nil }
            }
            .confirmationDialog(
                "Delete “\(editing.deleting?.name ?? "")”?",
                isPresented: Binding(get: { editing.deleting != nil }, set: { if !$0 { editing.deleting = nil } })
            ) {
                Button("Delete Playlist", role: .destructive) {
                    if let playlist = editing.deleting { playlists.delete(playlist.id) }
                    editing.deleting = nil
                }
            } message: {
                Text("Only the rules go: the music stays in your library.")
            }
    }
}

// MARK: - A playlist's page

/// A playlist's tracks under its name, with Play; a smart one shows its rules and Edit Rules.
/// A smart playlist is worked out again whenever the library or its rules change (#127).
struct MacPlaylistView: View {
    enum Source: Hashable {
        case smart(SmartPlaylist)
        case plex(PlexPlaylist)
    }

    let source: Source
    let model: ConnectModel
    let playlists: PlaylistLibrary
    let editing: PlaylistEditing

    @Environment(\.playback) private var playback
    @State private var tracks: PlaylistTracks?
    @State private var failed = false
    @State private var selection: PlaylistTracks.Row.ID?

    private struct LoadKey: Hashable {
        let source: Source
        let libraryVersion: Int
        let generation: Int
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.horizontal, 28)
                .padding(.top, ShelfLayout.macHeaderTop)
                .padding(.bottom, 14)
            Divider()
            content
        }
        .background(Palette.background)
        .task(id: LoadKey(source: source, libraryVersion: playlists.libraryVersion, generation: model.libraryGeneration)) {
            await load()
        }
    }

    private var title: String {
        switch source {
        case .smart(let playlist): playlist.name
        case .plex(let playlist): playlist.title
        }
    }

    private var kind: String {
        switch source {
        case .smart: "SMART PLAYLIST"
        case .plex(let playlist): playlist.isSmart ? "PLEX SMART PLAYLIST" : "PLEX PLAYLIST"
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(meta)
                    .font(Typeface.mono(9.5, weight: .medium))
                    .tracking(0.8)
                    .foregroundStyle(Palette.ink3)
                Text(title)
                    .font(Typeface.display(42))
                    .tracking(-0.8)
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
            }
            if case .smart(let playlist) = source {
                Text(SmartPlaylistSummary.text(playlist))
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.ink2)
                    .lineLimit(2)
            }
            HStack(spacing: 10) {
                Button("Play", systemImage: "play.fill") { play(from: 0) }
                    .buttonStyle(.borderedProminent)
                    .tint(Palette.ink)
                    .disabled(tracks?.rows.isEmpty ?? true)
                if case .smart(let playlist) = source {
                    Button("Edit Rules…") { editing.edit(playlist) }
                        .disabled(!playlists.canSave)
                }
                Spacer()
            }
            .controlSize(.large)
        }
    }

    private var meta: String {
        var parts = [kind]
        if let tracks {
            parts.append(SmartPlaylistSummary.count(tracks.rows.count, "track").uppercased())
            if tracks.duration > 0 { parts.append(SmartPlaylistSummary.duration(tracks.duration)) }
        }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private var content: some View {
        if failed {
            ContentUnavailableView(
                "Couldn't reach the server", systemImage: "wifi.slash",
                description: Text("This playlist lives on your server. It lists once the server answers."))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let tracks {
            if tracks.rows.isEmpty {
                ContentUnavailableView(
                    "Nothing matches yet", systemImage: "music.note.list",
                    description: Text(emptyText(tracks)))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                list(tracks)
            }
        } else {
            ProgressView()
                .controlSize(.small)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func emptyText(_ tracks: PlaylistTracks) -> String {
        if tracks.unlistedAlbums > 0 {
            return "\(SmartPlaylistSummary.count(tracks.unlistedAlbums, "album")) may match once the server can list their tracks."
        }
        return "No music in the library matches these rules. It updates as the library changes."
    }

    private func list(_ tracks: PlaylistTracks) -> some View {
        List(selection: $selection) {
            ForEach(Array(tracks.rows.enumerated()), id: \.element.id) { index, row in
                HStack(spacing: 12) {
                    Text("\(index + 1)")
                        .font(Typeface.mono(10))
                        .foregroundStyle(Palette.ink3)
                        .frame(width: 32, alignment: .trailing)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(row.title)
                            .font(.system(size: 13))
                            .foregroundStyle(Palette.ink)
                        Text([row.artist, row.album].filter { !$0.isEmpty }.joined(separator: " — "))
                            .font(.system(size: 11))
                            .foregroundStyle(Palette.ink2)
                    }
                    .lineLimit(1)
                    Spacer(minLength: 8)
                    Text(row.duration.map(SmartPlaylistSummary.clock) ?? "")
                        .font(Typeface.mono(10))
                        .foregroundStyle(Palette.ink3)
                }
                .padding(.vertical, 2)
                .contentShape(.rect)
                .tag(row.id)
                .contextMenu {
                    Button("Play from Here") { play(from: index) }
                }
                .accessibilityAction(named: "Play from here") { play(from: index) }
            }
            if let note = note(tracks) {
                Text(note)
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.ink3)
                    .selectionDisabled()
            }
        }
        .listStyle(.inset)
        .scrollContentBackground(.hidden)
        // Double-click, or Return, plays from the chosen track.
        .contextMenu(forSelectionType: PlaylistTracks.Row.ID.self) { _ in
        } primaryAction: { ids in
            guard let id = ids.first, let index = tracks.rows.firstIndex(where: { $0.id == id }) else { return }
            play(from: index)
        }
    }

    private func note(_ tracks: PlaylistTracks) -> String? {
        var notes: [String] = []
        if tracks.isLimited { notes.append("The list stops at the playlist's limit.") }
        if tracks.unlistedAlbums > 0 {
            notes.append(
                "\(SmartPlaylistSummary.count(tracks.unlistedAlbums, "more album")) may match: their tracks aren't on this Mac yet, and list once the server answers.")
        }
        return notes.isEmpty ? nil : notes.joined(separator: " ")
    }

    private func load() async {
        failed = false
        switch source {
        case .smart(let playlist):
            guard playlists.library != nil else { return }
            if let found = await playlists.tracks(of: playlist, model: model) { tracks = found }
        case .plex(let playlist):
            do {
                tracks = try await playlists.tracks(of: playlist, model: model)
            } catch {
                guard !Task.isCancelled else { return }
                failed = true
                Logger(subsystem: "com.silachev.bsides", category: "playlists")
                    .error("Couldn't list a Plex playlist: \(PlexToken.redacting("\(error)"), privacy: .public)")
            }
        }
        #if DEBUG
            Logger(subsystem: "com.silachev.bsides", category: "playlists").notice(
                "Playlist \(title, privacy: .public): \(tracks?.rows.count ?? -1) tracks from \(tracks?.albumCount ?? 0) albums, \(tracks?.unlistedAlbums ?? 0) unlisted")
            if UserDefaults.standard.bool(forKey: "BSidesPlayPlaylist"), !Self.autoplayed, tracks?.rows.isEmpty == false {
                Self.autoplayed = true
                play(from: 0)
            }
        #endif
    }

    #if DEBUG
        /// `-BSidesPlayPlaylist YES` plays the playlist `-BSidesSection` opened, once, as a click
        /// would: a run can't click from a script.
        private static var autoplayed = false
    #endif

    private func play(from index: Int) {
        guard let playback, let tracks, !tracks.rows.isEmpty else { return }
        Task {
            if !tracks.plexTracks.isEmpty {
                await playback.play(plexTracks: tracks.plexTracks, startingAt: index)
            } else {
                await playback.play(smart: tracks.smartTracks, albums: tracks.smartAlbums, startingAt: index)
            }
        }
    }
}

// MARK: - Words

/// A smart playlist in words, for its page and the editor.
enum SmartPlaylistSummary {
    static func text(_ playlist: SmartPlaylist) -> String {
        var text: String
        if playlist.rules.isEmpty {
            text = "Everything in the library"
        } else {
            let rules = playlist.rules.map(rule)
            text = rules.joined(separator: playlist.match == .all ? ", and " : ", or ")
            text = text.prefix(1).uppercased() + text.dropFirst()
        }
        if let limit = playlist.limit {
            text += ". At most \(count(limit.count, limit.unit == .albums ? "album" : "track"))"
        }
        let sort = playlist.sort
        text += ". By \(sort.key.title.lowercased())"
        if sort.key != .random, sort.descending != sort.key.descendsByDefault { text += ", reversed" }
        return text + "."
    }

    static func rule(_ rule: SmartRule) -> String {
        "\(rule.field.title.lowercased()) \(rule.op.title) \(value(rule))"
    }

    static func value(_ rule: SmartRule) -> String {
        switch rule.field.kind {
        case .text, .tags: return "“\(rule.text)”"
        case .number:
            let low = SmartRule.whole(rule.number)
            return rule.op == .between ? "\(low) and \(SmartRule.whole(rule.upper))" : "\(low)"
        case .decade: return "the \(SmartRule.whole(rule.number))s"
        case .stars:
            let stars = rule.number.isFinite ? rule.number : 0
            return stars == stars.rounded() ? count(SmartRule.whole(stars), "star") : "\(stars.formatted()) stars"
        case .duration:
            return rule.op == .between
                ? "\(clock(rule.number)) and \(clock(rule.upper))" : clock(rule.number)
        case .date:
            switch rule.op {
            case .inTheLast, .notInTheLast: return "\(SmartRule.whole(rule.number)) \(rule.period.rawValue)"
            default: return rule.date.formatted(date: .abbreviated, time: .omitted)
            }
        }
    }

    static func count(_ n: Int, _ noun: String) -> String {
        "\(n.formatted()) \(noun)\(n == 1 ? "" : "s")"
    }

    /// 4:05, or 1:02:05.
    static func clock(_ seconds: Double) -> String {
        let total = max(SmartRule.whole(seconds), 0)
        let (hours, minutes, rest) = (total / 3600, total / 60 % 60, total % 60)
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, rest)
            : String(format: "%d:%02d", minutes, rest)
    }

    /// 3 H 12 MIN, or 42 MIN.
    static func duration(_ seconds: Double) -> String {
        let minutes = max(SmartRule.whole((seconds / 60).rounded()), 0)
        return minutes >= 60 ? "\(minutes / 60) H \(minutes % 60) MIN" : "\(minutes) MIN"
    }
}
#endif
