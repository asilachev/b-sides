import BSidesDemo
import BSidesKit
import Foundation

#if canImport(UIKit)
    import UIKit
#endif

extension ConnectModel.Environment {
    /// The app's own: the token in the Keychain, the choice in `UserDefaults`, the cache in
    /// Application Support (AGENTS.md → Ground rules).
    static var app: Self {
        Self(
            credentials: KeychainCredentialsStore(),
            choices: UserDefaultsLibraryChoiceStore(),
            cacheRoot: try? LibraryStore.defaultRoot(),
            makeLibrary: ServerLibrary.make,
            demoLibrary: { DemoPlexLibrary() }
        )
    }
}

/// The seam where a connected server becomes a `PlexLibrary` (#55).
///
/// The HTTP client on top of `PlexServerConnection` comes with #47. Until it lands, loading a real
/// library stops here with words the user can read, and "Try the demo" still works.
enum ServerLibrary {
    @Sendable
    nonisolated static func make(_ connection: PlexServerConnection) throws -> any PlexLibrary {
        throw ConnectError.serverLibraryUnavailable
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
