#if os(macOS)
import BSidesKit
import SwiftUI

/// The Mac's menus (#22, #70): Find in the Edit menu, the mini player in the Window menu, and a
/// Controls menu with the standard playback and volume shortcuts and Go to Current Song (#86).
/// Media keys go through Now Playing, which the `Player` sets up (`NowPlaying` in BSidesKit).
struct MacCommands: Commands {
    let model: ConnectModel
    let playback: AppPlayback
    let goToPlaying: GoToPlaying
    @FocusedValue(\.libraryWindow) private var window
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(after: .textEditing) {
            Button("Find Album") { window?.findAlbum() }
                .keyboardShortcut("f")
                .disabled(window == nil)
        }
        CommandGroup(before: .windowArrangement) {
            Button("Mini Player") { openWindow(id: "mini-player") }
                .keyboardShortcut("m", modifiers: [.command, .shift])
        }
        CommandMenu("Controls") {
            // Space, ⌘→ and ⌘← are the search field's own while it's typed in: the menu stands
            // aside then, or it would take them from the text.
            let typing = window?.isSearchFocused ?? false
            Button(playback.isPlaying ? "Pause" : "Play") {
                if let window {
                    // With nothing queued, the library window plays the album in the middle.
                    window.playPause()
                } else {
                    Task { await playback.player.togglePlayPause() }
                }
            }
            .keyboardShortcut(.space, modifiers: [])
            .disabled(typing || (window == nil && !playback.hasTrack))
            Button("Next") { Task { await playback.next() } }
                .keyboardShortcut(.rightArrow, modifiers: .command)
                .disabled(!playback.hasTrack || typing)
            Button("Previous") { Task { await playback.previous() } }
                .keyboardShortcut(.leftArrow, modifiers: .command)
                .disabled(!playback.hasTrack || typing)
            Divider()
            // ⌘↑ and ⌘↓, as in the Mac's Music app (#70). A text field moves its caret to the
            // start or the end with them, so they stand aside while the search field is typed in.
            Button("Volume Up") { playback.volumeUp() }
                .keyboardShortcut(.upArrow, modifiers: .command)
                .disabled(typing || playback.player.volume >= 1)
            Button("Volume Down") { playback.volumeDown() }
                .keyboardShortcut(.downArrow, modifiers: .command)
                .disabled(typing || playback.player.volume <= 0)
            Divider()
            // ⌘L, as in the Mac's Music app (#86): rolls the shelf back to the album that plays.
            Button("Go to Current Song") { goToPlaying.request() }
                .keyboardShortcut("l")
                .disabled(!GoToPlaying.isAvailable(model: model, playback: playback))
        }
    }
}
#endif
