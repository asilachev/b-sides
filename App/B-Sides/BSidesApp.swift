import BSidesDemo
import BSidesKit
import SwiftUI

/// B-Sides: one multiplatform app for the iPhone and the Mac (docs/decisions.md → Native SwiftUI).
///
/// Until the real library arrives (#7), the app shows the made-up demo library, which doubles as
/// a demo mode: 120 invented albums with generated covers (AGENTS.md → Ground rules).
@main
struct BSidesApp: App {
    private let albums: [ShelfAlbum]
    private let covers: CoverStore

    init() {
        let library = DemoPlexLibrary()
        albums = ShelfOrder.byArtist(library.allAlbums).map(ShelfAlbum.init)
        covers = CoverStore(library: library, server: "demo")
    }

    var body: some Scene {
        WindowGroup {
            ShelfScreen(albums: albums, covers: covers, position: Self.launchPosition, fling: Self.launchFling)
                #if DEBUG && os(iOS)
                .task { Self.applyLaunchOrientation() }
                #endif
                #if os(macOS)
                // Room for the 232 pt shelf, its A–Z bar and the caption.
                .frame(minWidth: 640, minHeight: 600)
                #endif
        }
        #if os(macOS)
        .defaultSize(width: 1_100, height: 720)
        #endif
    }

    #if DEBUG && os(iOS)
    /// `-BSidesLandscape YES` turns a debug build to landscape: the simulator can't be rotated
    /// from the command line, and the landscape shelf needs checking too.
    private static func applyLaunchOrientation() {
        guard UserDefaults.standard.bool(forKey: "BSidesLandscape") else { return }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        for scene in scenes {
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight)) { _ in }
        }
    }
    #endif

    /// Where the shelf starts. A debug build takes `-BSidesShelfPosition <records>` on the
    /// command line, a fraction for a mid-swipe, so screenshots can show any state.
    private static var launchPosition: Double {
        #if DEBUG
        UserDefaults.standard.double(forKey: "BSidesShelfPosition")
        #else
        0
        #endif
    }

    /// `-BSidesShelfFling <records a second>` in a debug build flings the shelf two seconds
    /// after launch, to watch the glide and the snap without a finger.
    private static var launchFling: Double {
        #if DEBUG
        UserDefaults.standard.double(forKey: "BSidesShelfFling")
        #else
        0
        #endif
    }
}
