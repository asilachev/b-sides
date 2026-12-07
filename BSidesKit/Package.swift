// swift-tools-version: 6.2
import PackageDescription

// The app's logic with no UI: Plex, the library, playback and the shelf's geometry.
// The SwiftUI app in App/ depends on it; `swift test` runs without Xcode.
let package = Package(
    name: "BSidesKit",
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [
        .library(name: "BSidesKit", targets: ["BSidesKit"]),
        // The made-up library for tests, previews and screenshots (#3). A separate product, so
        // the app ships without the fixtures unless a preview or screenshot target asks for them.
        .library(name: "BSidesDemo", targets: ["BSidesDemo"]),
    ],
    targets: [
        .target(name: "BSidesKit", swiftSettings: [.treatAllWarnings(as: .error)]),
        .target(
            name: "BSidesDemo",
            dependencies: ["BSidesKit"],
            resources: [.copy("DemoLibrary")],
            swiftSettings: [.treatAllWarnings(as: .error)]
        ),
        // Warnings fail the tests too, so CI fails on any warning (#2).
        .testTarget(
            name: "BSidesKitTests",
            dependencies: ["BSidesKit", "BSidesDemo"],
            swiftSettings: [.treatAllWarnings(as: .error)]
        ),
    ]
)
