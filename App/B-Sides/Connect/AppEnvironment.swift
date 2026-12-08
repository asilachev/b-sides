import BSidesDemo
import BSidesKit
import Foundation

#if canImport(UIKit)
    import UIKit
#endif

extension ConnectModel.Environment {
    /// The app's own: the token in the Keychain, the choice in `UserDefaults`, the cache in
    /// Application Support (AGENTS.md → Ground rules), and each server's music over HTTP
    /// (`PlexServerLibrary`, #47).
    static var app: Self {
        Self(
            credentials: KeychainCredentialsStore(),
            choices: UserDefaultsLibraryChoiceStore(),
            cacheRoot: try? LibraryStore.defaultRoot(),
            // Caches/Covers: the servers' cover art, and Caches/B-Sides/Levels: their tracks'
            // loudness for the seekprint (#79), which sign-out removes with the library.
            signOutFolders: [
                try? CoverCache.defaultDirectory(server: "_").deletingLastPathComponent(),
                try? TrackLevelsCache.root(),
            ]
            .compactMap { $0 },
            demoLibrary: { DemoPlexLibrary() }
        )
    }
}

extension ConnectModel.Device {
    /// This device as plex.tv lists it under Authorized Devices, from UIKit or AppKit.
    static var current: Self {
        let version =
            Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
            ?? "0"
        #if os(macOS)
            return Self(version: version, kind: "Mac", name: Host.current().localizedName ?? "Mac")
        #else
            return Self(
                version: version, kind: UIDevice.current.model, name: UIDevice.current.name)
        #endif
    }
}
