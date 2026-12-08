#if os(macOS)
import BSidesKit
import SwiftUI
import os

/// The Mac's library window (frame `Mac · Shelf`, #22): the sidebar, the shelf in the main area,
/// and the inspector: Now Playing, or the album in the middle (#70).
///
/// There's no toolbar (#95): the content runs under a transparent title bar that holds only the
/// window's buttons. The search field sits at the top of the sidebar, as in the Mac's Music app;
/// the View menu opens and closes the inspector (⌥⌘I) and the sidebar (⌥⌘S); and while the
/// inspector doesn't show Now Playing, a strip at the foot of the sidebar shows what plays.
///
/// The sidebar is the system's own, so it gets the Mac's own glass (docs/design.md → Liquid
/// Glass); the shelf and the inspector stay solid.
struct MacLibraryWindow: View {
    let model: ConnectModel
    let library: LoadedLibrary
    let covers: CoverStore

    @Environment(\.playback) private var playback
    @Environment(\.history) private var history
    @Environment(\.goToPlaying) private var goToPlaying
    /// The shelf's order, as `SortedShelf` keeps it, to find the playing album in it (#86).
    @AppStorage("ShelfOrder", store: StorageLocation.defaults) private var order: AlbumOrder = .artist
    /// The main area's view, as `ShelfScreen` keeps it, for the View menu (#108).
    @AppStorage(ShelfViewMode.defaultsKey, store: StorageLocation.defaults) private var viewMode: ShelfViewMode = .shelf
    /// This window, to bring it forward when the mini player asks for the playing album.
    @State private var window = WindowHolder()
    @State private var section: SidebarItem? = MacLibraryWindow.launchSection
    /// The library's artists, genres and styles, grouped once per library (#107).
    @State private var browse = LibraryBrowse(albums: [])
    @State private var stations = MacStations()
    /// The smart playlists and the server's own (#127).
    @State private var playlists = PlaylistLibrary.shared
    @State private var editing = PlaylistEditing()
    @State private var suggestions = SmartSuggestions()
    /// The artist and the genre or style chosen, kept while the sidebar is elsewhere.
    @State private var artist: String?
    @State private var tag: String?
    @State private var selection = ShelfSelection()
    @State private var columns = NavigationSplitViewVisibility.all
    @State private var showsInspector = MacLibraryWindow.launchShowsInspector
    @State private var inspectorPane = MacInspectorPane()
    @State private var isSearching = false
    @FocusState private var searchFocused: Bool

    var body: some View {
        NavigationSplitView(columnVisibility: $columns) {
            MacSidebar(
                model: model, library: library, covers: covers, section: $section,
                artistCount: browse.artists.count, hasStations: !stations.stations.isEmpty,
                playlists: playlists, editing: editing,
                showsNowPlaying: !showsNowPlaying
            )
            .navigationSplitViewColumnWidth(min: 200, ideal: 232, max: 300)
            // The View menu opens and closes the sidebar (⌥⌘S): no button for it (#95).
            .toolbar(removing: .sidebarToggle)
        } detail: {
            // One container for every place, so a change of place swaps what's in it, not the
            // split view's detail item (#156).
            ZStack { detail }
                // Wide enough for the header's chips and view switch; the sidebar's and the
                // inspector's minimums add to it while they show (`MacWindowSize`, #201).
                .frame(minWidth: MacWindowSize.mainAreaMinWidth)
                // While the inspector is hidden, a floating button brings it back (#152); the
                // album card's scrim covers it.
                .overlay(alignment: .topTrailing) {
                    if !showsInspector {
                        ShowInspectorButton { withAnimation { showsInspector = true } }
                            .transition(.opacity)
                    }
                }
                // The middle album's card over the main area (#151), under the inspector.
                .overlay { albumCard }
                .inspector(isPresented: $showsInspector) {
                    MacInspector(
                        model: model, library: library, selection: selection, covers: covers,
                        pane: shownPane,
                        choose: { inspectorPane.choose($0) },
                        hide: { showsInspector = false }
                    )
                    .inspectorColumnWidth(min: 300, ideal: 340, max: 420)
                }
        }
        // The search field at the top of the sidebar, as in the Mac's Music app (#95). It rolls
        // the shelf to the best match as you type; Return hands the keys back to the shelf.
        .searchable(text: $selection.search, isPresented: $isSearching, placement: .sidebar, prompt: "Search")
        .searchFocused($searchFocused)
        .onSubmit(of: .search) {
            section = .shelf
            searchFocused = false
            selection.focusRequests += 1
        }
        .onChange(of: selection.search) { _, search in
            if !search.isEmpty { section = .shelf }
        }
        // The card belongs to the shelf it opened over.
        .onChange(of: section) { selection.showsCard = false }
        .onChange(of: library, initial: true) { _, library in
            browse = LibraryBrowse(albums: library.albums)
            suggestions = SmartSuggestions(albums: library.albums)
            // Smart playlists follow the library: a refresh evaluates them again (#127).
            playlists.follow(library, model: model)
        }
        .task(id: model.libraryGeneration) {
            await stations.load(model: model, library: library)
            await playlists.loadPlex(model: model)
            #if DEBUG
            openLaunchPlaylist()
            #endif
        }
        .modifier(PlaylistSheets(
            playlists: playlists, editing: editing, suggestions: suggestions,
            show: { section = .smart($0) }))
        // A deleted playlist, or one the server dropped, leaves the shelf in its place.
        .onChange(of: playlists.smart.map(\.id)) { _, ids in
            if case .smart(let id) = section, !ids.contains(id) { section = .shelf }
        }
        .onChange(of: playlists.plex.map(\.ratingKey)) { _, keys in
            if case .plex(let key) = section, !keys.contains(key) { section = .shelf }
        }
        // No toolbar: no title and no bar behind the window's buttons (#95).
        .toolbar(removing: .title)
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        // No focus rings on the window's controls (#95). The focus still moves, for the keys,
        // Full Keyboard Access and VoiceOver.
        .focusEffectDisabled()
        // Playing something new brings Now Playing up (`MacInspectorPane`, #70).
        .onChange(of: playback?.player.queue, initial: true) { _, queue in
            inspectorPane.queueChanged(queue ?? PlayQueue())
        }
        #if DEBUG
        // What the inspector shows, for checking a run without a screenshot (#70, #95).
        .onChange(of: showsInspector ? "\(shownPane)" : "hidden", initial: true) { _, shown in
            Logger(subsystem: "com.silachev.bsides", category: "mac")
                .notice("Inspector: \(shown, privacy: .public), sidebar now playing \(!showsNowPlaying)")
        }
        #endif
        // "Go to Current Song" (#86), from the menu, the inspector or the mini player.
        .onChange(of: goToPlaying?.requests) { rollToPlaying() }
        .background(WindowReader(holder: window))
        #if DEBUG
        .task {
            // `-BSidesGoToPlaying <seconds>` in a debug build asks for the playing album that
            // long after launch, as ⌘L would: a run can't press keys from a script.
            let delay = UserDefaults.standard.double(forKey: "BSidesGoToPlaying")
            guard delay > 0 else { return }
            try? await Task.sleep(for: .seconds(delay))
            goToPlaying?.request()
        }
        .task {
            // The window's size from `-BSidesWindowSize`, then its chrome and the menus'
            // shortcuts, for checking a run without a screenshot (#95, #96).
            try? await Task.sleep(for: .seconds(1))
            MacDebugReport.resize(window.window)
            try? await Task.sleep(for: .seconds(1))
            MacDebugReport.window(window.window)
        }
        .task {
            // `-BSidesRenderStatistics <folder>` draws the Statistics screen offscreen (#130).
            if let history { await StatisticsRender.renderIfAsked(history: history.history, model: model, library: library) }
        }
        // `-BSidesSwitchBench YES` times the switches (#149).
        .modifier(MacSwitchBench(
            section: $section, artist: $artist, tag: $tag, order: $order, viewMode: $viewMode,
            selection: selection, browse: $browse, playlists: playlists))
        .onChange(of: showsAlbumCard, initial: true) { _, shows in
            Logger(subsystem: "com.silachev.bsides", category: "mac")
                .notice("Album card: \(shows ? "open" : "closed", privacy: .public)")
        }
        .task {
            // `-BSidesAlbumCard YES` opens the middle album's card two seconds after launch, as
            // Space would (#151); `-BSidesRenderAlbumCard <folder>` draws it offscreen into PNGs.
            guard UserDefaults.standard.bool(forKey: "BSidesAlbumCard") else { return }
            try? await Task.sleep(for: .seconds(2))
            withAnimation(AlbumCardOverlay.animation) { selection.showsCard = true }
        }
        .task {
            if let playback {
                await AlbumCardRender.renderIfAsked(model: model, library: library, playback: playback)
            }
        }
        .task {
            // `-BSidesRenderMainArea <folder>` draws the main area with the inspector hidden (#152).
            await MainAreaRender.renderIfAsked(model: model, library: library)
        }
        #endif
        .focusedSceneValue(
            \.libraryWindow,
            LibraryWindowActions(
                isSearchFocused: searchFocused,
                shelf: selection,
                showsShelf: section?.showsShelf == true,
                showsAlbumCard: showsAlbumCard,
                albumCount: library.albums.count,
                showsSidebar: columns != .detailOnly,
                showsInspector: showsInspector,
                viewMode: viewMode,
                findAlbum: {
                    selection.showsCard = false
                    section = .shelf
                    if columns == .detailOnly { columns = .all }
                    isSearching = true
                    searchFocused = true
                },
                playPause: {
                    Task { await playback?.playPause(orPlay: selection.album?.id, from: model) }
                },
                press: { selection.press($0) },
                toggleAlbumCard: {
                    withAnimation(AlbumCardOverlay.animation) { selection.showsCard.toggle() }
                },
                toggleSidebar: {
                    withAnimation { columns = columns == .detailOnly ? .all : .detailOnly }
                },
                toggleInspector: { showsInspector.toggle() },
                showView: { mode in
                    // From a place without a shelf, such as Stations, it goes to the Shelf, as Go
                    // to Current Song does; an artist's or a genre's shelf stays and changes its
                    // view (#107).
                    if section?.showsShelf != true { section = .shelf }
                    viewMode = mode
                }
            ))
    }

    /// `-BSidesHideInspector YES` in a debug build opens the window with the inspector hidden,
    /// to check the shelf and the sidebar's now-playing strip without it (#95).
    private static var launchShowsInspector: Bool {
        #if DEBUG
        !UserDefaults.standard.bool(forKey: "BSidesHideInspector")
        #else
        true
        #endif
    }

    /// `-BSidesSection artists|tags|stations|statistics` in a debug build opens the window there, to check
    /// those views without a click (#107).
    private static var launchSection: SidebarItem {
        #if DEBUG
        switch UserDefaults.standard.string(forKey: "BSidesSection") {
        case "artists": return .artists
        case "tags": return .tags
        case "stations": return .stations
        case "listen": return .listen
        case "statistics": return .statistics
        default: return .shelf
        }
        #else
        return .shelf
        #endif
    }

    #if DEBUG
    /// `-BSidesSection playlist -BSidesPlaylist <name>` in a debug build opens the smart or Plex
    /// playlist of that name once the server's list is in (#127); `-BSidesEditPlaylist YES` opens a
    /// smart one's editor.
    private func openLaunchPlaylist() {
        guard UserDefaults.standard.string(forKey: "BSidesSection") == "playlist",
            let name = UserDefaults.standard.string(forKey: "BSidesPlaylist")
        else { return }
        if let smart = playlists.smart.first(where: { $0.name == name }) {
            section = .smart(smart.id)
            // `-BSidesEditPlaylist YES` opens its rule editor too.
            if UserDefaults.standard.bool(forKey: "BSidesEditPlaylist") { editing.edit(smart) }
        } else if let plex = playlists.plex.first(where: { $0.title == name }) {
            section = .plex(plex.ratingKey)
        }
        Logger(subsystem: "com.silachev.bsides", category: "mac")
            .notice("Launch playlist \(name, privacy: .public): \(String(describing: section), privacy: .public)")
    }
    #endif

    /// Rolls the shelf to the album that plays and selects it, in the shelf's current order,
    /// showing the shelf first if the sidebar was elsewhere (#86); the window comes forward when
    /// the mini player asked.
    private func rollToPlaying() {
        guard let target = ShelfPlaying(playback?.track, in: library, order: order) else { return }
        section = .shelf
        selection.rollTo = ShelfSelection.RollTo(
            albumID: target.albumID, index: target.index, serial: (selection.rollTo?.serial ?? 0) + 1)
        if let window = window.window, !window.isKeyWindow {
            window.makeKeyAndOrderFront(nil)
            NSApplication.shared.activate()
        }
        #if DEBUG
            Logger(subsystem: "com.silachev.bsides", category: "mac").notice(
                "Go to Current Song: album \(target.albumID, privacy: .public) at \(target.index) of \(library.albums.count) by \(order.rawValue, privacy: .public)")
        #endif
    }

    /// The inspector's pane: Now Playing while something is loaded, unless the user chose the
    /// album.
    private var shownPane: MacInspectorPane.Pane {
        inspectorPane.shown(isLoaded: playback?.hasTrack ?? false)
    }

    /// Whether the middle album's card is open: only over a shelf, and with an album to show.
    private var showsAlbumCard: Bool {
        selection.showsCard && section?.showsShelf == true && selection.album != nil
    }

    /// Space's card for the middle album (#151): it follows the shelf as ← and → roll it.
    @ViewBuilder
    private var albumCard: some View {
        if showsAlbumCard, let album = selection.album {
            AlbumCardOverlay(
                model: model, library: library, album: album, covers: covers,
                close: { withAnimation(AlbumCardOverlay.animation) { selection.showsCard = false } })
        }
    }

    private var showsNowPlaying: Bool {
        showsInspector && shownPane == .nowPlaying
    }

    @ViewBuilder
    private var detail: some View {
        switch section ?? .shelf {
        case .shelf:
            LibraryShelf(model: model, library: library, covers: covers, selection: selection)
                .safeAreaInset(edge: .bottom) {
                    if let problem = model.refreshProblem {
                        RefreshNote(model: model, problem: problem)
                    }
                }
                // The window's name in the Window menu; the title bar doesn't show it (#95).
                .navigationTitle("Shelf")
        case .artists:
            MacBrowseView(
                kind: .artists, model: model, library: library, browse: browse, covers: covers,
                selection: selection, chosen: $artist)
                .navigationTitle("Artists")
        case .tags:
            MacBrowseView(
                kind: .tags, model: model, library: library, browse: browse, covers: covers,
                selection: selection, chosen: $tag)
                .navigationTitle("Genres & styles")
        case .stations:
            MacStationsView(model: model, library: library, covers: covers, stations: stations.stations)
                .navigationTitle("Stations")
        case .smart(let id):
            if let playlist = playlists.playlist(id) {
                MacPlaylistView(source: .smart(playlist), model: model, playlists: playlists, editing: editing)
                    // Another playlist starts from an empty list, not the last one's tracks.
                    .id(id)
                    .navigationTitle(playlist.name)
            }
        case .plex(let key):
            if let playlist = playlists.plex.first(where: { $0.ratingKey == key }) {
                MacPlaylistView(source: .plex(playlist), model: model, playlists: playlists, editing: editing)
                    .id(key)
                    .navigationTitle(playlist.title)
            }
        case .listen:
            placeholder("Listen", systemImage: "play.circle", text: "What you played lately and what to play next comes here.")
        case .statistics:
            if let history {
                StatisticsView(history: history.history, library: library, covers: covers)
                    .navigationTitle("Statistics")
            }
        case .offline:
            MacOfflineView(model: model, library: library, covers: covers)
                .navigationTitle("Offline")
        }
    }

    private func placeholder(_ title: String, systemImage: String, text: String) -> some View {
        ContentUnavailableView(title, systemImage: systemImage, description: Text(text))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Palette.background)
            .navigationTitle(title)
    }
}

/// The sidebar's places (frame `Mac · Shelf` → Sidebar), in its order: Listen, Shelf, Artists,
/// Genres & styles, Stations (#107), Offline, then the playlists (#127). Listen and Offline come
/// with their own issues.
enum SidebarItem: Hashable {
    case listen, shelf, artists, tags, stations, offline, statistics
    /// A smart playlist (#127).
    case smart(SmartPlaylist.ID)
    /// One of the server's own playlists, by its rating key (#127).
    case plex(String)

    /// Whether the place shows a shelf, which takes the shelf's keys (#96).
    var showsShelf: Bool {
        self == .shelf || self == .artists || self == .tags
    }
}

struct MacSidebar: View {
    let model: ConnectModel
    let library: LoadedLibrary
    let covers: CoverStore
    @Binding var section: SidebarItem?
    let artistCount: Int
    /// Stations show only when the server makes some (#107).
    let hasStations: Bool
    let playlists: PlaylistLibrary
    let editing: PlaylistEditing
    /// Whether the strip with what plays shows at the foot: while the inspector doesn't show Now
    /// Playing, so the window always has one transport and never two (#70, #95).
    let showsNowPlaying: Bool

    @Environment(\.playback) private var playback

    var body: some View {
        List(selection: $section) {
            Label("Listen", systemImage: "play.circle").tag(SidebarItem.listen)
            Label("Shelf", systemImage: "square.stack")
                .badge(library.albums.count)
                .tag(SidebarItem.shelf)
            Label("Artists", systemImage: "music.microphone")
                .badge(artistCount)
                .tag(SidebarItem.artists)
            Label("Genres & styles", systemImage: "tag").tag(SidebarItem.tags)
            if hasStations {
                Label("Stations", systemImage: "dot.radiowaves.left.and.right").tag(SidebarItem.stations)
            }
            Label("Offline", systemImage: "arrow.down.circle")
                .badge(playback?.offline.downloads.count ?? 0)
                .tag(SidebarItem.offline)
            Label("Statistics", systemImage: "chart.bar.xaxis").tag(SidebarItem.statistics)
            Section {
                MacPlaylistRows(playlists: playlists, editing: editing)
            } header: {
                MacPlaylistsHeader(playlists: playlists, editing: editing)
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 8) {
                if showsNowPlaying, let playback, playback.hasTrack {
                    SidebarNowPlaying(model: model, playback: playback, library: library, covers: covers)
                }
                ServerCard(library: library)
            }
            .padding(10)
        }
    }
}

/// What plays, at the foot of the sidebar while the inspector doesn't show Now Playing (#95):
/// the cover, the title and artist, and play or pause. A click on the cover or the title goes
/// back to the album on the shelf, as ⌘L does (#86). It replaces the toolbar's transport (#43).
private struct SidebarNowPlaying: View {
    let model: ConnectModel
    let playback: AppPlayback
    let library: LoadedLibrary
    let covers: CoverStore

    @Environment(\.goToPlaying) private var goToPlaying

    var body: some View {
        HStack(spacing: 10) {
            goToAlbum {
                HStack(spacing: 10) {
                    InspectorCover(album: album, covers: covers, size: 36)
                        .frame(width: 36, height: 36)
                        .clipShape(.rect(cornerRadius: 4))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(playback.track?.title ?? "Loading…")
                            .font(.callout.weight(.semibold))
                        Text(playback.track?.artist ?? "")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .lineLimit(1)
                    Spacer(minLength: 0)
                }
            }
            Button(playback.isPlaying ? "Pause" : "Play", systemImage: playback.isPlaying ? "pause.fill" : "play.fill") {
                Task { await playback.player.togglePlayPause() }
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.plain)
            .font(.system(size: 15))
            .frame(width: 28, height: 28)
            .contentShape(.rect)
            .help(playback.isPlaying ? "Pause (Space)" : "Play (Space)")
        }
        .padding(6)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 9))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Now Playing")
    }

    /// The playing track's album on the shelf, for its cover.
    private var album: ShelfAlbum? {
        guard let track = playback.track else { return nil }
        return library.album(id: track.albumID, title: track.album, artist: track.artist).map(ShelfAlbum.init)
    }

    @ViewBuilder
    private func goToAlbum(@ViewBuilder _ label: () -> some View) -> some View {
        if let goToPlaying, GoToPlaying.isAvailable(model: model, playback: playback) {
            Button {
                goToPlaying.request()
            } label: {
                label()
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help("Go to the album on the shelf (⌘L)")
            .accessibilityHint("Goes to the album on the shelf")
        } else {
            label()
        }
    }
}

/// The server and library at the foot of the sidebar (frame `Mac · Shelf` → Server Card); a
/// click opens the settings.
private struct ServerCard: View {
    let library: LoadedLibrary

    var body: some View {
        SettingsLink {
            HStack(spacing: 10) {
                Image(systemName: library.isDemo ? "sparkles" : "server.rack")
                    .frame(width: 30, height: 30)
                    .background(.quaternary, in: .rect(cornerRadius: 7))
                VStack(alignment: .leading, spacing: 1) {
                    Text(library.serverName ?? "Demo")
                        .font(.callout.weight(.semibold))
                    Text(library.title)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help("Settings")
    }
}

/// What the library window lets its menus do (#22, #96), published while the window is in front.
struct LibraryWindowActions {
    /// Plain keys go to the search field while it's being typed in, not to the menus.
    var isSearchFocused: Bool
    /// The shelf's focus is read from here by the menus, not by the window: the window's body
    /// would otherwise run again each time a new shelf takes the focus (#156).
    var shelf: ShelfSelection
    /// ← and → act on the shelf only while it has the focus or its card shows.
    var isShelfFocused: Bool { showsShelf && shelf.isFocused }
    /// A shelf shows, as the shelf, the grid or the list, so Return plays its middle album (#151).
    var showsShelf: Bool
    /// The middle album's card is open (#151).
    var showsAlbumCard: Bool
    var albumCount: Int
    var showsSidebar: Bool
    var showsInspector: Bool
    /// The main area's view (#108).
    var viewMode: ShelfViewMode
    var findAlbum: () -> Void
    var playPause: () -> Void
    /// A key for the shelf: roll it, or play the middle album.
    var press: (ShelfSelection.Key.Action) -> Void
    /// Opens or closes the middle album's card (Space on the shelf, #151).
    var toggleAlbumCard: () -> Void
    var toggleSidebar: () -> Void
    var toggleInspector: () -> Void
    /// Shows the shelf, the grid or the list (⌘1, ⌘2, ⌘3).
    var showView: (ShelfViewMode) -> Void
}

extension FocusedValues {
    @Entry var libraryWindow: LibraryWindowActions?
}
#endif
