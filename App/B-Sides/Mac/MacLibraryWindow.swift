#if os(macOS)
import BSidesKit
import SwiftUI
import os

/// The Mac's library window (frame `Mac · Shelf`, #22): the sidebar, the shelf at the Mac's
/// record height in the main area, and the inspector: Now Playing, or the album in the middle
/// (#70).
///
/// The window's toolbar and sidebar are the system's own, so they get the Mac's own glass
/// (docs/design.md → Liquid Glass); the shelf and the inspector stay solid.
struct MacLibraryWindow: View {
    let model: ConnectModel
    let library: LoadedLibrary
    let covers: CoverStore

    @Environment(\.playback) private var playback
    @Environment(\.goToPlaying) private var goToPlaying
    /// The shelf's order, as `SortedShelf` keeps it, to find the playing album in it (#86).
    @AppStorage("ShelfOrder", store: StorageLocation.defaults) private var order: AlbumOrder = .artist
    /// This window, to bring it forward when the mini player asks for the playing album.
    @State private var window = WindowHolder()
    @State private var section: SidebarItem? = .shelf
    @State private var selection = ShelfSelection()
    @State private var showsInspector = true
    @State private var inspectorPane = MacInspectorPane()
    @State private var isSearching = false
    @FocusState private var searchFocused: Bool

    var body: some View {
        NavigationSplitView {
            MacSidebar(library: library, section: $section)
                .navigationSplitViewColumnWidth(min: 200, ideal: 232, max: 300)
        } detail: {
            detail
                .toolbar {
                    // The small transport from #43, only while the inspector doesn't show Now
                    // Playing: the window always has one transport, never two (#70).
                    if let playback, !showsNowPlaying {
                        ToolbarItem(placement: .navigation) {
                            ToolbarTransport(player: playback.player)
                        }
                    }
                }
                .inspector(isPresented: $showsInspector) {
                    MacInspector(
                        model: model, library: library, album: selection.album, covers: covers,
                        pane: shownPane,
                        choose: { inspectorPane.choose($0) },
                        hide: { showsInspector = false }
                    )
                    .inspectorColumnWidth(min: 300, ideal: 340, max: 420)
                }
        }
        // Playing something new brings Now Playing up (`MacInspectorPane`, #70).
        .onChange(of: playback?.player.queue, initial: true) { _, queue in
            inspectorPane.queueChanged(queue ?? PlayQueue())
        }
        #if DEBUG
        // What the inspector shows, for checking a run without a screenshot (#70).
        .onChange(of: showsInspector ? "\(shownPane)" : "hidden", initial: true) { _, shown in
            Logger(subsystem: "com.silachev.bsides", category: "mac")
                .notice("Inspector: \(shown, privacy: .public), toolbar transport \(!showsNowPlaying)")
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
        .onChange(of: selection.album?.id) { _, id in
            // The album in the middle, by rating key only, for checking a run's rolls.
            Logger(subsystem: "com.silachev.bsides", category: "mac")
                .notice("Shelf middle: album \(id ?? "none", privacy: .public)")
        }
        #endif
        // The album shows under the shelf too, unless the inspector shows it (#22).
        .onChange(of: showsInspector && shownPane == .album, initial: true) { _, inspectorShowsAlbum in
            selection.showsCaption = !inspectorShowsAlbum
        }
        .focusedSceneValue(
            \.libraryWindow,
            LibraryWindowActions(
                isSearchFocused: searchFocused,
                findAlbum: {
                    section = .shelf
                    isSearching = true
                    searchFocused = true
                },
                playPause: {
                    Task { await playback?.playPause(orPlay: selection.album?.id, from: model) }
                }
            ))
    }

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
                .searchable(
                    text: $selection.search, isPresented: $isSearching, placement: .toolbar,
                    prompt: "Find an album")
                .searchFocused($searchFocused)
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Inspector", systemImage: "sidebar.trailing") { showsInspector.toggle() }
                            .help(showsInspector ? "Hide the inspector" : "Show Now Playing and the album")
                    }
                }
                .navigationTitle("Shelf")
        case .listen:
            placeholder("Listen", systemImage: "play.circle", text: "What you played lately and what to play next comes here.")
        case .offline:
            placeholder("Offline", systemImage: "arrow.down.circle", text: "Albums you download to this Mac show here.")
        }
    }

    private func placeholder(_ title: String, systemImage: String, text: String) -> some View {
        ContentUnavailableView(title, systemImage: systemImage, description: Text(text))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Palette.background)
            .navigationTitle(title)
    }
}

/// The sidebar's places (frame `Mac · Shelf` → Sidebar). Listen and Offline come with their own
/// issues; playlists come with theirs, so the section is empty for now.
enum SidebarItem: Hashable {
    case listen, shelf, offline
}

struct MacSidebar: View {
    let library: LoadedLibrary
    @Binding var section: SidebarItem?

    var body: some View {
        List(selection: $section) {
            Label("Listen", systemImage: "play.circle").tag(SidebarItem.listen)
            Label("Shelf", systemImage: "square.stack")
                .badge(library.albums.count)
                .tag(SidebarItem.shelf)
            Label("Offline", systemImage: "arrow.down.circle").tag(SidebarItem.offline)
            Section("Playlists") {
                Text("No playlists yet")
                    .foregroundStyle(.secondary)
                    .selectionDisabled()
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) {
            ServerCard(library: library)
                .padding(10)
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

/// What the library window lets its menus do (#22), published while the window is in front.
struct LibraryWindowActions {
    /// Plain keys go to the search field while it's being typed in, not to the Controls menu.
    var isSearchFocused: Bool
    var findAlbum: () -> Void
    var playPause: () -> Void
}

extension FocusedValues {
    @Entry var libraryWindow: LibraryWindowActions?
}
#endif
