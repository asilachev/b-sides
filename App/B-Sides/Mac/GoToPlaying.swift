#if os(macOS)
import AppKit
import BSidesKit
import Observation
import SwiftUI

/// "Go to Current Song" (#86), asked from anywhere in the app: ⌘L in the Controls menu, a click
/// on Now Playing's cover or title, or on the mini player, which is another window. The library
/// window listens and rolls its shelf to the album that plays (`MacLibraryWindow`).
@MainActor @Observable
final class GoToPlaying {
    /// Counts the requests; the library window acts on each change.
    private(set) var requests = 0

    func request() {
        requests += 1
    }

    /// Whether there's an album to go to: something plays and its album is on the shelf
    /// (`ShelfPlaying` in BSidesKit). The menu item and the clicks are disabled otherwise.
    static func isAvailable(model: ConnectModel, playback: AppPlayback?) -> Bool {
        guard case .ready(let library) = model.phase else { return false }
        return ShelfPlaying.album(of: playback?.track, in: library) != nil
    }
}

extension EnvironmentValues {
    @Entry var goToPlaying: GoToPlaying?
}

/// The window a view is in, so the library window can come to the front when the mini player
/// asks it to go to the album that plays.
final class WindowHolder {
    weak var window: NSWindow?
}

struct WindowReader: NSViewRepresentable {
    let holder: WindowHolder

    func makeNSView(context: Context) -> ReaderView {
        let view = ReaderView()
        view.holder = holder
        return view
    }

    func updateNSView(_ view: ReaderView, context: Context) {
        view.holder = holder
        holder.window = view.window
    }

    final class ReaderView: NSView {
        var holder: WindowHolder?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            holder?.window = window
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}
#endif
