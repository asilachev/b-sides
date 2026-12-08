#if os(macOS) && DEBUG
import AppKit
import BSidesKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import os

/// `-BSidesRenderAlbumCard <folder>` in a debug build draws the album card offscreen with
/// `ImageRenderer` into PNGs in that folder, then quits (#151): screenshots without Screen
/// Recording. It draws an album of one disc with its second track marked as playing, a double
/// album, and the card in a small window.
enum AlbumCardRender {
    static func renderIfAsked(model: ConnectModel, library: LoadedLibrary, playback: AppPlayback) async {
        guard let path = UserDefaults.standard.string(forKey: "BSidesRenderAlbumCard"), !path.isEmpty
        else { return }
        let logger = Logger(subsystem: "com.silachev.bsides", category: "mac")
        let folder = URL(filePath: path, directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let covers = CoverStore(library: model.library ?? UnreachableLibrary(), server: library.isDemo ? "demo" : "_")
        let sorted = AlbumOrder.artist.sorted(library.albums)
        var shots: [(name: String, album: Album, tracks: [Track], room: CGSize, playing: Bool)] = []
        // The first album of a single disc and the first of two, by the shelf's A–Z order.
        var single: (Album, [Track])?
        var double: (Album, [Track])?
        for album in sorted where single == nil || double == nil {
            guard let tracks = try? await model.tracks(album: album.id).tracks, !tracks.isEmpty else { continue }
            let discs = Set(tracks.compactMap(\.discNumber)).count
            if discs > 1, double == nil { double = (album, tracks) }
            if discs <= 1, single == nil, tracks.count >= 8 { single = (album, tracks) }
        }
        if let (album, tracks) = single {
            shots.append(("album-card", album, tracks, CGSize(width: 1000, height: 640), true))
            shots.append(("album-card-small", album, tracks, CGSize(width: 640, height: 460), false))
        }
        if let (album, tracks) = double {
            shots.append(("album-card-two-discs", album, tracks, CGSize(width: 1000, height: 640), false))
        }
        for shot in shots {
            let shelfAlbum = ShelfAlbum(shot.album)
            let size = AlbumCard.Size(room: shot.room)
            await covers.load(shelfAlbum, pixels: Int(size.cover * 2))
            let card = AlbumCard(
                album: shelfAlbum, label: shot.album.label, tracks: .loaded(shot.tracks, offline: false),
                currentTrack: shot.playing ? shot.tracks.dropFirst().first?.id : nil,
                covers: covers, size: size, play: { _ in }, shuffle: {}, close: {}, scrolls: false)
            // On the shelf's grey with the scrim, as it shows over the main area.
            let scene = ZStack {
                Palette.background
                Color.black.opacity(0.16)
                card
            }
            .frame(width: shot.room.width, height: shot.room.height)
            .environment(\.playback, playback)
            .environment(\.colorScheme, .light)
            let renderer = ImageRenderer(content: scene)
            renderer.scale = 2
            guard let image = renderer.cgImage else {
                logger.error("Couldn't render \(shot.name, privacy: .public)")
                continue
            }
            let url = folder.appending(path: shot.name + ".png")
            if let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) {
                CGImageDestinationAddImage(destination, image, nil)
                CGImageDestinationFinalize(destination)
            }
            logger.notice(
                "Album card rendered: \(url.path, privacy: .public) \(image.width)x\(image.height), card \(Int(size.width))×\(Int(size.height)), cover \(Int(size.cover))")
        }
        NSApplication.shared.terminate(nil)
    }
}
#endif
