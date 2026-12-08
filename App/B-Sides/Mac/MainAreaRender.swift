#if os(macOS) && DEBUG
import AppKit
import BSidesKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import os

/// `-BSidesRenderMainArea <folder>` in a debug build draws the Mac's main area offscreen with
/// `ImageRenderer`, as it shows while the inspector is hidden, with the button that brings it
/// back (#152), into PNGs in that folder, then quits: screenshots without Screen Recording.
/// `ImageRenderer` draws no Liquid Glass, so the button shows without its glass.
enum MainAreaRender {
    static func renderIfAsked(model: ConnectModel, library: LoadedLibrary) async {
        guard let path = UserDefaults.standard.string(forKey: "BSidesRenderMainArea"), !path.isEmpty
        else { return }
        let logger = Logger(subsystem: "com.silachev.bsides", category: "mac")
        let folder = URL(filePath: path, directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let covers = CoverStore(library: model.library ?? UnreachableLibrary(), server: library.isDemo ? "demo" : "_")
        for album in AlbumOrder.artist.sorted(library.albums).prefix(24) {
            await covers.load(ShelfAlbum(album), pixels: 480)
        }
        for (name, size) in [("main-area-inspector-hidden", CGSize(width: 1100, height: 720)), ("main-area-inspector-hidden-narrow", CGSize(width: 720, height: 600))] {
            let scene = SortedShelf(library: library.albums, covers: covers)
                .overlay(alignment: .topTrailing) { ShowInspectorButton {} }
                .frame(width: size.width, height: size.height)
                .environment(\.colorScheme, .light)
            let renderer = ImageRenderer(content: scene)
            renderer.scale = 2
            guard let image = renderer.cgImage else {
                logger.error("Couldn't render \(name, privacy: .public)")
                continue
            }
            let url = folder.appending(path: name + ".png")
            if let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) {
                CGImageDestinationAddImage(destination, image, nil)
                CGImageDestinationFinalize(destination)
            }
            logger.notice("Main area rendered: \(url.path, privacy: .public) \(image.width)x\(image.height)")
        }
        NSApplication.shared.terminate(nil)
    }
}
#endif
