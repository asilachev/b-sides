import Foundation

/// The Mac's keyboard shortcuts, in one scheme (docs/design.md → On the Mac → Keys, #96).
///
/// Modelled on the Mac's own Music app and Apple's Human Interface Guidelines (docs/research.md →
/// Mac shortcuts):
/// - plain keys act on the shelf: ← and → roll it, Return plays the middle album, Space opens
///   the middle album's card, as Space opens Quick Look in Finder, and plays or pauses wherever
///   else the focus is (#151);
/// - ⌘ with an arrow controls playback: ⌘← and ⌘→ the track, ⌘↑ and ⌘↓ the volume, and ⌥⌘← and
///   ⌥⌘→ move within the track, as in Music;
/// - ⌘ with a letter goes somewhere: ⌘K to the sidebar's search field, as the frame `Mac · Shelf`
///   shows it (#104), with ⌘F, the Mac's standard Find, doing the same; ⌘L to the current song;
/// - ⌥⌘ with a letter opens and closes the window's panes: ⌥⌘S the sidebar, ⌥⌘I the inspector;
/// - ⌘ with a digit picks the main area's view, as Finder's ⌘1 to ⌘4 pick its views: ⌘1 the
///   shelf, ⌘2 the grid, ⌘3 the list (#108).
///
/// The mini player keeps ⇧⌘M, Music's other shortcut for it: the HIG's standard shortcuts give
/// ⌥⌘M to minimizing all of an app's windows, so it isn't ours to take.
///
/// The app's menus show each command with its shortcut and ask `isEnabled` whether it may act:
/// a command that stands aside leaves its key to whatever has focus, such as the search field.
public enum MacCommand: String, CaseIterable, Sendable {
    // The shelf: plain keys.
    case previousAlbum, nextAlbum, playAlbum, albumCard, playPause
    // Playback: ⌘ with an arrow.
    case previousTrack, nextTrack, skipBack, skipForward, volumeUp, volumeDown
    // Going somewhere: ⌘ with a letter.
    case search, find, goToCurrentSong
    // The window's panes and windows: ⌥⌘ with a letter.
    case toggleSidebar, toggleInspector, miniPlayer
    // The main area's view: ⌘ with a digit.
    case viewShelf, viewGrid, viewList

    /// The menu the command sits in; its title in the app.
    public enum Menu: String, Sendable {
        case edit = "Edit"
        case view = "View"
        case controls = "Controls"
        case window = "Window"
    }

    /// The view a `.views` command picks.
    public var viewMode: ShelfViewMode? {
        switch self {
        case .viewShelf: .shelf
        case .viewGrid: .grid
        case .viewList: .list
        default: nil
        }
    }

    /// Which part of the scheme the command belongs to.
    public enum Family: Sendable {
        /// Plain keys that act on the shelf.
        case shelf
        /// ⌘ with an arrow: the track and the volume.
        case playback
        /// ⌘ with a letter: somewhere to go.
        case goTo
        /// ⌥⌘ with a letter, or Music's ⇧⌘M: the panes and windows.
        case panes
        /// ⌘ with a digit: the shelf, the grid or the list.
        case views
    }

    public var family: Family {
        switch self {
        case .previousAlbum, .nextAlbum, .playAlbum, .albumCard, .playPause: .shelf
        case .previousTrack, .nextTrack, .skipBack, .skipForward, .volumeUp, .volumeDown: .playback
        case .search, .find, .goToCurrentSong: .goTo
        case .toggleSidebar, .toggleInspector, .miniPlayer: .panes
        case .viewShelf, .viewGrid, .viewList: .views
        }
    }

    public var shortcut: MacShortcut {
        switch self {
        case .previousAlbum: MacShortcut(.left)
        case .nextAlbum: MacShortcut(.right)
        case .playAlbum: MacShortcut(.return)
        // Space is the album card's on the focused shelf and Play/Pause's everywhere else:
        // `shortcut(in:)` gives it to one of them at a time (#151).
        case .albumCard: MacShortcut(.space)
        case .playPause: MacShortcut(.space)
        case .previousTrack: MacShortcut(.left, [.command])
        case .nextTrack: MacShortcut(.right, [.command])
        case .skipBack: MacShortcut(.left, [.option, .command])
        case .skipForward: MacShortcut(.right, [.option, .command])
        case .volumeUp: MacShortcut(.up, [.command])
        case .volumeDown: MacShortcut(.down, [.command])
        case .search: MacShortcut("k", [.command])
        case .find: MacShortcut("f", [.command])
        case .goToCurrentSong: MacShortcut("l", [.command])
        case .toggleSidebar: MacShortcut("s", [.option, .command])
        case .toggleInspector: MacShortcut("i", [.option, .command])
        case .miniPlayer: MacShortcut("m", [.shift, .command])
        case .viewShelf: MacShortcut("1", [.command])
        case .viewGrid: MacShortcut("2", [.command])
        case .viewList: MacShortcut("3", [.command])
        }
    }

    /// The shortcut the command's menu item holds now, or `nil` while it leaves its key to
    /// another command: Space opens the album card while the shelf has the focus or the card
    /// shows, and plays or pauses otherwise (#151). Both stay in the Controls menu.
    public func shortcut(in context: MacCommandContext) -> MacShortcut? {
        switch self {
        case .albumCard: Self.cardHoldsSpace(in: context) ? shortcut : nil
        case .playPause: Self.cardHoldsSpace(in: context) ? nil : shortcut
        default: shortcut
        }
    }

    /// Whether Space goes to the album card: on the focused shelf, as Space opens Quick Look on
    /// Finder's selection, and while the card shows, to close it.
    static func cardHoldsSpace(in context: MacCommandContext) -> Bool {
        !context.isTyping && (context.showsAlbumCard || (context.isShelfFocused && context.albumCount > 0))
    }

    public var menu: Menu {
        switch self {
        case .search, .find: .edit
        case .toggleSidebar, .toggleInspector, .viewShelf, .viewGrid, .viewList: .view
        case .miniPlayer: .window
        default: .controls
        }
    }

    /// The command's title in its menu. Play/Pause and the panes' toggles name what they'll do.
    public func title(in context: MacCommandContext) -> String {
        switch self {
        case .previousAlbum: "Previous Album"
        case .nextAlbum: "Next Album"
        case .playAlbum: "Play Album"
        case .albumCard: context.showsAlbumCard ? "Hide Album Card" : "Show Album Card"
        case .playPause: context.isPlaying ? "Pause" : "Play"
        case .previousTrack: "Previous"
        case .nextTrack: "Next"
        case .skipBack: "Back 10 Seconds"
        case .skipForward: "Forward 10 Seconds"
        case .volumeUp: "Volume Up"
        case .volumeDown: "Volume Down"
        case .search: "Search"
        case .find: "Find Album"
        case .goToCurrentSong: "Go to Current Song"
        case .toggleSidebar: context.showsSidebar ? "Hide Sidebar" : "Show Sidebar"
        case .toggleInspector: context.showsInspector ? "Hide Inspector" : "Show Inspector"
        case .miniPlayer: "Mini Player"
        // As Finder names its views: "as Icons", "as List".
        case .viewShelf: "as Shelf"
        case .viewGrid: "as Grid"
        case .viewList: "as List"
        }
    }

    /// Whether the command may act now. When it can't, its key goes on to whatever has focus.
    ///
    /// - Plain keys and arrows stand aside while the search field is typed in: there they type,
    ///   and move or select in the text (⌘← and ⌘→ to the line's ends, ⌘↑ and ⌘↓ to the
    ///   text's, ⌥⌘ with an arrow through it).
    /// - ← and → act on the shelf only while it has the keyboard focus or its album card shows,
    ///   so a focused seekprint or list keeps its arrows.
    /// - Return plays the middle album whenever a shelf, its grid or its list shows, wherever the
    ///   focus is: a click in the sidebar or an artist list used to leave Return with nowhere to
    ///   go (#151).
    public func isEnabled(in context: MacCommandContext) -> Bool {
        let typingSafe = !context.isTyping
        switch self {
        case .previousAlbum, .nextAlbum:
            return typingSafe && (context.isShelfFocused || context.showsAlbumCard) && context.albumCount > 1
        case .playAlbum:
            return typingSafe && context.showsShelf && context.albumCount > 0
        case .albumCard:
            return Self.cardHoldsSpace(in: context)
        case .playPause:
            return typingSafe && (context.hasTrack || (context.hasLibraryWindow && context.albumCount > 0))
        case .previousTrack, .nextTrack:
            return typingSafe && context.hasTrack
        case .skipBack, .skipForward:
            return typingSafe && context.hasTrack && context.hasDuration
        case .volumeUp:
            return typingSafe && context.volume < 1
        case .volumeDown:
            return typingSafe && context.volume > 0
        case .search, .find, .toggleSidebar, .toggleInspector, .viewShelf, .viewGrid, .viewList:
            return context.hasLibraryWindow
        case .goToCurrentSong:
            return context.canGoToCurrentSong
        case .miniPlayer:
            return true
        }
    }

    /// The commands of `menu`, in the order the menu lists them.
    public static func commands(in menu: Menu) -> [MacCommand] {
        allCases.filter { $0.menu == menu }
    }
}

/// A key and its modifiers, without AppKit or SwiftUI: the app maps it to a
/// `KeyboardShortcut`.
public struct MacShortcut: Hashable, Sendable, CustomStringConvertible {
    public enum Key: Hashable, Sendable {
        case character(Character)
        case space, `return`, left, right, up, down
    }

    public struct Modifiers: OptionSet, Hashable, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }

        public static let control = Modifiers(rawValue: 1)
        public static let option = Modifiers(rawValue: 2)
        public static let shift = Modifiers(rawValue: 4)
        public static let command = Modifiers(rawValue: 8)
    }

    public let key: Key
    public let modifiers: Modifiers

    public init(_ key: Key, _ modifiers: Modifiers = []) {
        self.key = key
        self.modifiers = modifiers
    }

    /// A letter, lower case, as menus take it.
    public init(_ letter: Character, _ modifiers: Modifiers = []) {
        self.init(.character(Character(letter.lowercased())), modifiers)
    }

    /// As a menu shows it, modifiers in the HIG's order (Control, Option, Shift, Command):
    /// "⌥⌘I", "⌘←", "Space".
    public var description: String {
        var text = ""
        if modifiers.contains(.control) { text += "⌃" }
        if modifiers.contains(.option) { text += "⌥" }
        if modifiers.contains(.shift) { text += "⇧" }
        if modifiers.contains(.command) { text += "⌘" }
        switch key {
        case .character(let letter): text += letter.uppercased()
        case .space: text += "Space"
        case .return: text += "↩"
        case .left: text += "←"
        case .right: text += "→"
        case .up: text += "↑"
        case .down: text += "↓"
        }
        return text
    }

    /// The system's own shortcuts that an app's commands must leave alone (Apple's HIG →
    /// Keyboards → Standard keyboard shortcuts, and the menus every Mac app gets).
    public static let reserved: Set<MacShortcut> = [
        MacShortcut(.space, [.command]),  // Spotlight
        MacShortcut(.space, [.control, .command]),  // Emoji & Symbols
        MacShortcut(.space, [.option, .command]),  // Spotlight's window
        MacShortcut("q", [.command]),  // Quit
        MacShortcut("w", [.command]),  // Close
        MacShortcut("w", [.option, .command]),  // Close All
        MacShortcut("h", [.command]),  // Hide
        MacShortcut("h", [.option, .command]),  // Hide Others
        MacShortcut("m", [.command]),  // Minimize
        MacShortcut("m", [.option, .command]),  // Minimize All
        MacShortcut(",", [.command]),  // Settings
        MacShortcut("?", [.command]),  // Help
        MacShortcut("f", [.control, .command]),  // Enter Full Screen
        MacShortcut("d", [.option, .command]),  // Show or hide the Dock
        MacShortcut("t", [.option, .command]),  // Show or hide a toolbar
        MacShortcut("c", [.command]), MacShortcut("v", [.command]), MacShortcut("x", [.command]),
        MacShortcut("a", [.command]), MacShortcut("z", [.command]), MacShortcut("z", [.shift, .command]),
        MacShortcut(".", [.command]),  // Cancel
        MacShortcut("g", [.command]),  // Find Next
        MacShortcut("e", [.command]),  // Use Selection for Find
    ]
}

/// What the menus need to know to enable a command (`MacCommand.isEnabled`).
public struct MacCommandContext: Equatable, Sendable {
    /// The library window is in front.
    public var hasLibraryWindow = false
    /// The search field is being typed in.
    public var isTyping = false
    /// The shelf has the keyboard focus.
    public var isShelfFocused = false
    /// A shelf shows in the main area, as the shelf, the grid or the list: the Shelf, an artist's
    /// or a genre's (#151).
    public var showsShelf = false
    /// The middle album's card is open over the shelf (#151).
    public var showsAlbumCard = false
    /// How many albums the shelf has.
    public var albumCount = 0
    /// Something is queued to pause, resume or skip.
    public var hasTrack = false
    public var isPlaying = false
    /// The track's length is known, so it can be moved through.
    public var hasDuration = false
    /// The player's volume, from 0 to 1.
    public var volume = 1.0
    /// The album that plays is on the shelf (`ShelfPlaying`).
    public var canGoToCurrentSong = false
    public var showsSidebar = true
    public var showsInspector = true

    public init(
        hasLibraryWindow: Bool = false, isTyping: Bool = false, isShelfFocused: Bool = false,
        showsShelf: Bool = false, showsAlbumCard: Bool = false, albumCount: Int = 0, hasTrack: Bool = false, isPlaying: Bool = false,
        hasDuration: Bool = false, volume: Double = 1, canGoToCurrentSong: Bool = false,
        showsSidebar: Bool = true, showsInspector: Bool = true
    ) {
        self.hasLibraryWindow = hasLibraryWindow
        self.isTyping = isTyping
        self.isShelfFocused = isShelfFocused
        self.showsShelf = showsShelf
        self.showsAlbumCard = showsAlbumCard
        self.albumCount = albumCount
        self.hasTrack = hasTrack
        self.isPlaying = isPlaying
        self.hasDuration = hasDuration
        self.volume = volume
        self.canGoToCurrentSong = canGoToCurrentSong
        self.showsSidebar = showsSidebar
        self.showsInspector = showsInspector
    }
}
