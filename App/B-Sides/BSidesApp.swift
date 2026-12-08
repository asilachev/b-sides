import BSidesKit
import SwiftUI
import os

/// B-Sides: one multiplatform app for the iPhone and the Mac (docs/decisions.md → Native SwiftUI).
///
/// It opens on sign-in, or on the shelf from the cache when a library was loaded before; "Try the
/// demo" shows the made-up library with no account (#55, AGENTS.md → Ground rules).
@main
struct BSidesApp: App {
    @State private var model: ConnectModel
    /// One player for the app, following the library on the shelf (#43, #58).
    @State private var playback: AppPlayback
    /// Every play, for the Statistics screen (#130).
    @State private var history: AppHistory
    /// Last.fm, in builds with its key (#129).
    @State private var lastFM: AppLastFM?
    #if os(macOS)
    /// "Go to Current Song" from the menu, the inspector or the mini player (#86).
    @State private var goToPlaying = GoToPlaying()
    #endif
    @Environment(\.scenePhase) private var scenePhase
    #if os(iOS)
    /// Hands the downloads' background session its events when the system wakes the app (#23).
    @UIApplicationDelegateAdaptor(DownloadsAppDelegate.self) private var appDelegate
    #endif

    init() {
        // Before anything opens a store: an isolated run must never see the owner's data (#74).
        Self.isolateDataIfAsked()
        // Before the first view asks for the design's faces (#51).
        AppFonts.register()
        let model = ConnectModel(environment: .app, device: .current)
        let playback = AppPlayback()
        playback.follow(model)
        _model = State(initialValue: model)
        _playback = State(initialValue: playback)
        let history = AppHistory(playback: playback, model: model)
        _history = State(initialValue: history)
        // Last.fm hears the same plays the history records (#129, #130), and the ratings.
        let lastFM = AppLastFM.make()
        _lastFM = State(initialValue: lastFM)
        if let lastFM {
            history.recorder.listen { lastFM.handle($0) }
            playback.onRate = { [weak playback] item, stars in
                guard let info = await playback?.catalog.info(for: item) else { return }
                lastFM.rated(artist: info.artist, title: info.title, stars: stars)
            }
        }
    }

    /// `-BSidesIsolatedData <folder>` keeps the token, the defaults, the caches and the queue of a
    /// debug run in that folder, apart from the owner's (AGENTS.md → Running the app, #74).
    private static func isolateDataIfAsked() {
        #if DEBUG
            guard let path = UserDefaults.standard.string(forKey: "BSidesIsolatedData"), !path.isEmpty
            else { return }
            let root = URL(filePath: path, directoryHint: .isDirectory)
            StorageLocation.isolatedRoot = root
            // A folder the run can't write (outside the Mac sandbox's container) would otherwise
            // keep nothing, silently; stop the run instead, saying why (#105).
            if let problem = StorageLocation.problem(isolatedRoot: root) {
                Logger(subsystem: "com.silachev.bsides", category: "storage").fault("\(problem, privacy: .public)")
                FileHandle.standardError.write(Data((problem + "\n").utf8))
                assertionFailure(problem)
            }
        #endif
    }

    var body: some Scene {
        WindowGroup {
            ConnectView(model: model)
                .environment(\.playback, playback)
                .environment(\.history, history)
                .environment(\.lastFM, lastFM)
                #if os(macOS)
                .environment(\.goToPlaying, goToPlaying)
                #endif
                .task {
                    #if DEBUG && os(iOS)
                    Self.applyLaunchOrientation()
                    #endif
                    await model.start()
                    await Self.debugLaunch(model)
                }
                .onChange(of: scenePhase) { _, phase in
                    // Saved on the way out, so a relaunch resumes there; the reports that waited
                    // go out on the way back (#43, #58).
                    switch phase {
                    case .active:
                        playback.flush()
                        history.flush()
                        lastFM?.flush()
                    case .inactive, .background: playback.save()
                    @unknown default: break
                    }
                }
                #if os(macOS)
                // The Mac app can quit or lose focus without the scene changing phase.
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    playback.save()
                    history.finish()
                }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
                    playback.save()
                }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    playback.flush()
                    history.flush()
                    lastFM?.flush()
                }
                #endif
                #if os(macOS)
                // The sidebar, the shelf from 232 pt with its A–Z bar and a row of the grid, and
                // the inspector (#22, #95, #201).
                .frame(minWidth: MacWindowSize.minWidth, minHeight: MacWindowSize.minHeight)
                #endif
        }
        #if os(macOS)
        .defaultSize(width: 1_360, height: 860)
        .commands {
            // The sidebar and the inspector open and close from `MacCommands`, with ⌥⌘S and ⌥⌘I
            // (#96), so the system's `SidebarCommands` and `InspectorCommands` stay out.
            MacCommands(model: model, playback: playback, goToPlaying: goToPlaying)
            // The system's "B-Sides Help" only said that help isn't available (HIG → The menu
            // bar → Help menu, #201). The Help menu stays, with its search of the menus, until
            // #197 writes the help.
            CommandGroup(replacing: .help) {}
        }
        #endif

        #if os(macOS)
        // The app's settings in the standard Settings window, ⌘, (#22).
        Settings {
            MacSettings(model: model)
                .environment(\.playback, playback)
                .environment(\.lastFM, lastFM)
        }

        // A small window with what's playing and the transport, in the Window menu (#22).
        Window("Mini Player", id: "mini-player") {
            MiniPlayer(model: model)
                // No focus rings, as in the library window (#95).
                .focusEffectDisabled()
                .environment(\.playback, playback)
                .environment(\.goToPlaying, goToPlaying)
        }
        .windowResizability(.contentSize)
        .defaultPosition(.topTrailing)
        // The Window menu's item is `MacCommands`', which has a shortcut; the scene's own has none.
        .commandsRemoved()
        #endif
    }

    #if DEBUG
    /// The debug launch has run.
    @MainActor private static var hasLaunched = false
    #endif

    /// `-BSidesLaunch demo` opens the demo and `-BSidesLaunch signIn` starts signing in, in a debug
    /// build, for screenshots: the simulator can't be tapped from a script.
    private static func debugLaunch(_ model: ConnectModel) async {
        #if DEBUG
        // Once per launch, as `start()` restores once: a second window mustn't open the demo
        // again (#201).
        guard !hasLaunched else { return }
        hasLaunched = true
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
