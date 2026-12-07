import Foundation

/// Who B-Sides says it is on every request to plex.tv and to a Plex server.
///
/// plex.tv lists the app under the user's Authorized Devices by these values, and expects the
/// client identifier on every call (Plex's API docs → Headers; docs/research.md, #5).
public struct PlexClientIdentity: Hashable, Sendable {
    /// The product name plex.tv shows. It has to differ from Plex's own products (Plex's API docs
    /// → Traditional Token Authentication, step 1).
    public static let product = "B-Sides"

    /// A random id made once per install and kept in the Keychain (`CredentialsStore`).
    public var clientIdentifier: String
    /// The app's version, `CFBundleShortVersionString`.
    public var version: String
    /// `iOS` or `macOS`.
    public var platform: String
    /// The system version, such as `26.1`.
    public var platformVersion: String
    /// A friendly device kind: `iPhone`, `iPad` or `Mac`.
    public var device: String
    /// The name the user gave the device, shown in Authorized Devices.
    public var deviceName: String

    public init(
        clientIdentifier: String,
        version: String,
        platform: String,
        platformVersion: String,
        device: String,
        deviceName: String
    ) {
        self.clientIdentifier = clientIdentifier
        self.version = version
        self.platform = platform
        self.platformVersion = platformVersion
        self.device = device
        self.deviceName = deviceName
    }

    /// The identity for the system this runs on. The app passes the device kind and name, which
    /// come from UIKit or AppKit on the main actor; BSidesKit has no UI.
    public static func current(
        clientIdentifier: String,
        version: String,
        device: String,
        deviceName: String
    ) -> PlexClientIdentity {
        #if os(macOS)
            let platform = "macOS"
        #else
            let platform = "iOS"
        #endif
        let system = ProcessInfo.processInfo.operatingSystemVersion
        let platformVersion = system.patchVersion == 0
            ? "\(system.majorVersion).\(system.minorVersion)"
            : "\(system.majorVersion).\(system.minorVersion).\(system.patchVersion)"
        return PlexClientIdentity(
            clientIdentifier: clientIdentifier,
            version: version,
            platform: platform,
            platformVersion: platformVersion,
            device: device,
            deviceName: deviceName
        )
    }

    /// The headers every request sends. `Accept: application/json` because a Plex server answers
    /// XML unless asked (Plex's API docs → Headers).
    public var headers: [String: String] {
        [
            "Accept": "application/json",
            "X-Plex-Client-Identifier": clientIdentifier,
            "X-Plex-Product": Self.product,
            "X-Plex-Version": version,
            "X-Plex-Platform": platform,
            "X-Plex-Platform-Version": platformVersion,
            "X-Plex-Device": device,
            "X-Plex-Device-Vendor": "Apple",
            "X-Plex-Device-Name": deviceName,
        ]
    }

    /// A request to `url` with these headers, and the token when the call needs one.
    public func request(
        _ url: URL,
        method: String = "GET",
        token: PlexToken? = nil
    ) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        for (name, value) in headers {
            request.setValue(value, forHTTPHeaderField: name)
        }
        if let token {
            request.setValue(token.value, forHTTPHeaderField: "X-Plex-Token")
        }
        return request
    }
}
