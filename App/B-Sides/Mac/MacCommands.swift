#if os(macOS)
import BSidesKit
import SwiftUI

/// The Mac's menus (#22, #70, #96): every shortcut has its place in a menu, in one scheme
/// (`MacCommand` in BSidesKit; docs/design.md → On the Mac → Keys). Find Album in the Edit menu;
/// the sidebar and the inspector in the View menu; the shelf, playback and Go to Current Song in
/// Controls; the mini player in the Window menu. Media keys go through Now Playing, which the
/// `Player` sets up (`NowPlaying` in BSidesKit).
struct MacCommands: Commands {
    let model: ConnectModel
    let playback: AppPlayback
    let goToPlaying: GoToPlaying
    @FocusedValue(\.libraryWindow) private var window
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(after: .textEditing) {
            item(.search)
            item(.find)
        }
        // In place of the system's sidebar and inspector items, which take ⌃⌘S and ⌃⌘I: the
        // HIG keeps Control for the system, and the scheme opens panes with ⌥⌘.
        CommandGroup(before: .toolbar) {
            // The views first, as in Finder's View menu, each ticked while it shows (#108).
            viewItem(.viewShelf)
            viewItem(.viewGrid)
            viewItem(.viewList)
            Divider()
            item(.toggleSidebar)
            item(.toggleInspector)
            Divider()
        }
        CommandGroup(before: .windowArrangement) {
            item(.miniPlayer)
        }
        CommandMenu("Controls") {
            item(.playPause)
            item(.playAlbum)
            item(.albumCard)
            Divider()
            item(.nextAlbum)
            item(.previousAlbum)
            Divider()
            item(.nextTrack)
            item(.previousTrack)
            item(.skipForward)
            item(.skipBack)
            Divider()
            // Shuffle and repeat (#77), without shortcuts, as in the Music app's Controls menu
            // (docs/design.md → On the Mac → Keys).
            // Read here, in the body, so the menu follows the player's changes.
            let isShuffled = playback.player.queue.isShuffled
            let repeatMode = playback.player.queue.repeatMode
            Toggle("Shuffle", isOn: Binding(
                get: { isShuffled },
                set: { on in Task { await playback.player.setShuffle(on) } }))
            Picker("Repeat", selection: Binding(
                get: { repeatMode },
                set: { mode in Task { await playback.player.setRepeatMode(mode) } })
            ) {
                Text("Off").tag(PlayQueue<String>.RepeatMode.off)
                Text("All").tag(PlayQueue<String>.RepeatMode.all)
                Text("One").tag(PlayQueue<String>.RepeatMode.one)
            }
            Divider()
            item(.volumeUp)
            item(.volumeDown)
            Divider()
            item(.goToCurrentSong)
        }
    }

    /// The command's menu item: its title, its shortcut, and enabled only when it may act, so
    /// its key otherwise goes to whatever has focus, such as the search field. Space moves
    /// between Play/Pause and the album card with the focus (`MacCommand.shortcut(in:)`, #151).
    private func item(_ command: MacCommand) -> some View {
        Button(command.title(in: context)) { perform(command) }
            .keyboardShortcut(command.shortcut(in: context)?.swiftUI)
            .disabled(!command.isEnabled(in: context))
    }

    /// A view's menu item: ticked while the view shows.
    private func viewItem(_ command: MacCommand) -> some View {
        Toggle(
            command.title(in: context),
            isOn: Binding {
                window?.viewMode == command.viewMode
            } set: { _ in
                perform(command)
            }
        )
        .keyboardShortcut(command.shortcut.swiftUI)
        .disabled(!command.isEnabled(in: context))
    }

    private var context: MacCommandContext {
        MacCommandContext(
            hasLibraryWindow: window != nil,
            isTyping: window?.isSearchFocused ?? false,
            isShelfFocused: window?.isShelfFocused ?? false,
            showsShelf: window?.showsShelf ?? false,
            showsAlbumCard: window?.showsAlbumCard ?? false,
            albumCount: window?.albumCount ?? 0,
            hasTrack: playback.hasTrack,
            isPlaying: playback.isPlaying,
            hasDuration: playback.player.duration != nil,
            volume: playback.player.volume,
            canGoToCurrentSong: GoToPlaying.isAvailable(model: model, playback: playback),
            showsSidebar: window?.showsSidebar ?? true,
            showsInspector: window?.showsInspector ?? true)
    }

    private func perform(_ command: MacCommand) {
        switch command {
        case .search, .find: window?.findAlbum()
        case .toggleSidebar: window?.toggleSidebar()
        case .toggleInspector: window?.toggleInspector()
        case .miniPlayer: openWindow(id: "mini-player")
        case .playPause:
            if let window {
                // With nothing queued, the library window plays the album in the middle.
                window.playPause()
            } else {
                Task { await playback.player.togglePlayPause() }
            }
        case .playAlbum: window?.press(.play)
        case .albumCard: window?.toggleAlbumCard()
        case .nextAlbum: window?.press(.roll(1))
        case .previousAlbum: window?.press(.roll(-1))
        case .nextTrack: Task { await playback.next() }
        case .previousTrack: Task { await playback.previous() }
        case .skipForward: playback.skip(by: 1)
        case .skipBack: playback.skip(by: -1)
        case .volumeUp: playback.volumeUp()
        case .volumeDown: playback.volumeDown()
        case .goToCurrentSong: goToPlaying.request()
        case .viewShelf, .viewGrid, .viewList:
            if let mode = command.viewMode { window?.showView(mode) }
        }
    }
}

extension MacShortcut {
    /// The shortcut as SwiftUI's menus take it.
    var swiftUI: KeyboardShortcut {
        let key: KeyEquivalent =
            switch self.key {
            case .character(let letter): KeyEquivalent(letter)
            case .space: .space
            case .return: .return
            case .left: .leftArrow
            case .right: .rightArrow
            case .up: .upArrow
            case .down: .downArrow
            }
        var flags: EventModifiers = []
        if modifiers.contains(.control) { flags.insert(.control) }
        if modifiers.contains(.option) { flags.insert(.option) }
        if modifiers.contains(.shift) { flags.insert(.shift) }
        if modifiers.contains(.command) { flags.insert(.command) }
        return KeyboardShortcut(key, modifiers: flags)
    }
}
#endif
