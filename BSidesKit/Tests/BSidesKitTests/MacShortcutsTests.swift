import Testing
@testable import BSidesKit

/// The Mac's shortcuts in one scheme (docs/design.md → On the Mac → Keys, #96).
@Suite("Mac shortcuts")
struct MacShortcutsTests {
    /// The library window in front, the shelf focused, something playing.
    let ready = MacCommandContext(
        hasLibraryWindow: true, isShelfFocused: true, albumCount: 20, hasTrack: true,
        isPlaying: true, hasDuration: true, volume: 0.5, canGoToCurrentSong: true)

    @Test("No two commands share a shortcut")
    func shortcutsAreUnique() {
        let shortcuts = MacCommand.allCases.map(\.shortcut)
        #expect(Set(shortcuts).count == shortcuts.count)
    }

    @Test("No command takes a system shortcut")
    func nothingTakesASystemShortcut() {
        for command in MacCommand.allCases {
            #expect(!MacShortcut.reserved.contains(command.shortcut), "\(command)")
        }
        // Not Control, which the HIG keeps for the system.
        #expect(MacCommand.allCases.allSatisfy { !$0.shortcut.modifiers.contains(.control) })
    }

    @Test("Plain keys act on the shelf")
    func plainKeysActOnTheShelf() {
        for command in MacCommand.allCases {
            #expect((command.family == .shelf) == command.shortcut.modifiers.isEmpty, "\(command)")
        }
        #expect(MacCommand.previousAlbum.shortcut == MacShortcut(.left))
        #expect(MacCommand.nextAlbum.shortcut == MacShortcut(.right))
        #expect(MacCommand.playAlbum.shortcut == MacShortcut(.return))
        #expect(MacCommand.playPause.shortcut == MacShortcut(.space))
    }

    @Test("Command with an arrow controls playback, as in the Mac's Music app")
    func commandArrowsControlPlayback() {
        let arrows: Set<MacShortcut.Key> = [.left, .right, .up, .down]
        for command in MacCommand.allCases where command.family == .playback {
            #expect(arrows.contains(command.shortcut.key), "\(command)")
            #expect(command.shortcut.modifiers.contains(.command), "\(command)")
            #expect(command.menu == .controls)
        }
        #expect(MacCommand.previousTrack.shortcut.description == "⌘←")
        #expect(MacCommand.nextTrack.shortcut.description == "⌘→")
        #expect(MacCommand.volumeUp.shortcut.description == "⌘↑")
        #expect(MacCommand.volumeDown.shortcut.description == "⌘↓")
        #expect(MacCommand.skipBack.shortcut.description == "⌥⌘←")
        #expect(MacCommand.skipForward.shortcut.description == "⌥⌘→")
    }

    @Test("Command with a letter goes somewhere; Option-Command opens and closes panes")
    func lettersGoSomewhereAndPanesUseOption() {
        #expect(MacCommand.search.shortcut.description == "⌘K")
        #expect(MacCommand.find.shortcut.description == "⌘F")
        #expect(MacCommand.goToCurrentSong.shortcut.description == "⌘L")
        #expect(MacCommand.toggleSidebar.shortcut.description == "⌥⌘S")
        #expect(MacCommand.toggleInspector.shortcut.description == "⌥⌘I")
        // Music's other shortcut for its mini player: ⌥⌘M is the system's Minimize All.
        #expect(MacCommand.miniPlayer.shortcut.description == "⇧⌘M")
        #expect(MacShortcut.reserved.contains(MacShortcut("m", [.option, .command])))
        for command in MacCommand.allCases where command.family == .goTo {
            #expect(command.shortcut.modifiers == .command)
        }
    }

    @Test("Command with a digit picks the view, as Finder's View menu does")
    func digitsPickTheView() {
        #expect(MacCommand.viewShelf.shortcut.description == "⌘1")
        #expect(MacCommand.viewGrid.shortcut.description == "⌘2")
        #expect(MacCommand.viewList.shortcut.description == "⌘3")
        let views = MacCommand.allCases.filter { $0.family == .views }
        #expect(views.compactMap(\.viewMode) == ShelfViewMode.allCases)
        for command in views {
            #expect(command.menu == .view)
            #expect(command.isEnabled(in: ready))
            // Typing in the search field leaves them working: ⌘ and a digit types nothing.
            var typing = ready
            typing.isTyping = true
            #expect(command.isEnabled(in: typing))
            #expect(!command.isEnabled(in: MacCommandContext()))
        }
        #expect(MacCommand.viewGrid.title(in: ready) == "as Grid")
    }

    @Test("Every command has a menu")
    func everyCommandIsInAMenu() {
        let listed = [MacCommand.Menu.edit, .view, .controls, .window].flatMap(MacCommand.commands(in:))
        #expect(Set(listed) == Set(MacCommand.allCases))
        #expect(listed.count == MacCommand.allCases.count)
    }

    @Test("Nothing but the window's own commands acts while the search field is typed in")
    func typingInSearchKeepsItsKeys() {
        var typing = ready
        typing.isTyping = true
        for command in MacCommand.allCases {
            let shortcut = command.shortcut
            // Plain keys and arrows type or move the caret in the field.
            let typesInField = shortcut.modifiers.isEmpty
                || [.left, .right, .up, .down].contains(shortcut.key)
            #expect(command.isEnabled(in: typing) == !typesInField, "\(command)")
        }
    }

    @Test("The arrows and Return act on the shelf only while it has the focus")
    func shelfKeysNeedTheShelfFocused() {
        var elsewhere = ready
        elsewhere.isShelfFocused = false
        #expect(!MacCommand.previousAlbum.isEnabled(in: elsewhere))
        #expect(!MacCommand.nextAlbum.isEnabled(in: elsewhere))
        #expect(!MacCommand.playAlbum.isEnabled(in: elsewhere))
        // Space plays or pauses wherever the focus is.
        #expect(MacCommand.playPause.isEnabled(in: elsewhere))
        #expect(MacCommand.previousAlbum.isEnabled(in: ready))
        #expect(MacCommand.playAlbum.isEnabled(in: ready))
    }

    @Test("Space plays the middle album when nothing is queued")
    func spaceWithNothingQueued() {
        let idle = MacCommandContext(hasLibraryWindow: true, albumCount: 3)
        #expect(MacCommand.playPause.isEnabled(in: idle))
        #expect(MacCommand.playPause.title(in: idle) == "Play")
        #expect(!MacCommand.nextTrack.isEnabled(in: idle))
        #expect(!MacCommand.skipForward.isEnabled(in: idle))
        #expect(!MacCommand.goToCurrentSong.isEnabled(in: idle))
        // From the mini player, with no library window, there's no album to play.
        #expect(!MacCommand.playPause.isEnabled(in: MacCommandContext()))
        #expect(MacCommand.playPause.title(in: ready) == "Pause")
    }

    @Test("Volume stops at its ends")
    func volumeStopsAtItsEnds() {
        var loud = ready
        loud.volume = 1
        #expect(!MacCommand.volumeUp.isEnabled(in: loud))
        #expect(MacCommand.volumeDown.isEnabled(in: loud))
        var quiet = ready
        quiet.volume = 0
        #expect(MacCommand.volumeUp.isEnabled(in: quiet))
        #expect(!MacCommand.volumeDown.isEnabled(in: quiet))
    }

    @Test("The panes' commands name what they'll do")
    func paneTitlesFollowTheirState() {
        var hidden = ready
        hidden.showsInspector = false
        hidden.showsSidebar = false
        #expect(MacCommand.toggleInspector.title(in: ready) == "Hide Inspector")
        #expect(MacCommand.toggleInspector.title(in: hidden) == "Show Inspector")
        #expect(MacCommand.toggleSidebar.title(in: ready) == "Hide Sidebar")
        #expect(MacCommand.toggleSidebar.title(in: hidden) == "Show Sidebar")
        #expect(!MacCommand.toggleInspector.isEnabled(in: MacCommandContext()))
    }
}
