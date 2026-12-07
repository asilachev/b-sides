import BSidesKit
import SwiftUI

/// B-Sides: one multiplatform app for the iPhone and the Mac (docs/decisions.md → Native SwiftUI).
@main
struct BSidesApp: App {
    @State private var model = ConnectModel(environment: .app, device: .current)

    var body: some Scene {
        WindowGroup {
            ConnectView(model: model)
                .task {
                    await model.start()
                    await Self.debugLaunch(model)
                }
                #if os(macOS)
                    .frame(minWidth: 640, minHeight: 600)
                #endif
        }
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
}
