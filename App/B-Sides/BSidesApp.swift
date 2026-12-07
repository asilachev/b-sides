import BSidesKit
import SwiftUI

/// B-Sides: one multiplatform app for the iPhone and the Mac (docs/decisions.md → Native SwiftUI).
///
/// It opens on sign-in, or on the shelf from the cache when a library was loaded before; "Try the
/// demo" shows the made-up library with no account (#55, AGENTS.md → Ground rules).
@main
struct BSidesApp: App {
    @State private var model = ConnectModel(environment: .app, device: .current)

    var body: some Scene {
        WindowGroup {
            ConnectView(model: model)
                .task {
                    #if DEBUG && os(iOS)
                    Self.applyLaunchOrientation()
                    #endif
                    await model.start()
                    await Self.debugLaunch(model)
                }
                #if os(macOS)
                // Room for the 232 pt shelf, its A–Z bar and the caption.
                .frame(minWidth: 640, minHeight: 600)
                #endif
        }
        #if os(macOS)
        .defaultSize(width: 1_100, height: 720)
        #endif
    }

    /// `-BSidesLaunch demo` opens the demo and `-BSidesLaunch signIn` starts signing in, in a debug
    /// build, for screenshots: the simulator can't be tapped from a script.
    private static func debugLaunch(_ model: ConnectModel) async {
        #if DEBUG
        switch UserDefaults.standard.string(forKey: "BSidesLaunch") {
        case "demo": await model.tryDemo()
        case "signIn": await model.signIn()
        default: break
        }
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
    static var launchPosition: Double {
        #if DEBUG
        UserDefaults.standard.double(forKey: "BSidesShelfPosition")
        #else
        0
        #endif
    }

    /// `-BSidesShelfFling <records a second>` in a debug build flings the shelf two seconds
    /// after launch, to watch the glide and the snap without a finger.
    static var launchFling: Double {
        #if DEBUG
        UserDefaults.standard.double(forKey: "BSidesShelfFling")
        #else
        0
        #endif
    }
}
