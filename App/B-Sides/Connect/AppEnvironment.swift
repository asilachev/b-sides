import BSidesDemo
import BSidesKit
import Foundation

#if canImport(UIKit)
    import UIKit
#endif

extension ConnectModel.Environment {
    /// The app's own: the token in the Keychain on the iPhone and in a file on the Mac (#103),
    /// the choice in `UserDefaults`, the cache in Application Support (AGENTS.md → Ground rules),
    /// and each server's music over HTTP (`PlexServerLibrary`, #47).
    static var app: Self {
        Self(
            credentials: credentials,
            choices: UserDefaultsLibraryChoiceStore(),
            cacheRoot: try? LibraryStore.defaultRoot(),
            // Caches/Covers: the servers' cover art, and Caches/B-Sides/Levels: their tracks'
            // loudness for the seekprint (#79), which sign-out removes with the library.
            signOutFolders: [
                try? CoverCache.defaultDirectory(server: "_").deletingLastPathComponent(),
                try? TrackLevelsCache.root(),
                // Application Support/B-Sides/Audio: the servers' music kept on disk (#128).
                try? AudioStore.defaultRoot(),
            ]
            .compactMap { $0 },
            demoLibrary: { DemoPlexLibrary(copies: demoCopies) }
        )
    }
}

extension ConnectModel.Environment {
    /// `-BSidesDemoCopies <n>` in a debug build repeats the demo's albums `n` times, to try the
    /// views with a big library: 84 copies make 10,080 albums (#108).
    nonisolated private static var demoCopies: Int {
        #if DEBUG
        max(UserDefaults.standard.integer(forKey: "BSidesDemoCopies"), 1)
        #else
        1
        #endif
    }

    /// Where the token and the client identifier live. The Mac's login keychain asks for the
    /// password after every rebuild, so the Mac keeps them in a file in its container, moving over
    /// once what an earlier build left in the Keychain if it reads without a prompt (#103). An
    /// isolated run (#74) never looks in the Keychain.
    private static var credentials: any CredentialsStore {
        #if os(macOS)
            guard let file = try? FileCredentialsStore.defaultFile() else {
                // Application Support is always there on the Mac; with nowhere to save, the
                // sign-in lasts until quit rather than reaching for the Keychain.
                return InMemoryCredentialsStore()
            }
            return FileCredentialsStore(
                file: file,
                legacy: StorageLocation.isIsolated ? nil : LegacyKeychainCredentials())
        #else
            return KeychainCredentialsStore()
        #endif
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
