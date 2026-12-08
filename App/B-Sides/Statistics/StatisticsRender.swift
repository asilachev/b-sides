#if os(macOS) && DEBUG
import AppKit
import BSidesKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import os

/// `-BSidesRenderStatistics <folder>` in a debug build draws the Statistics screen offscreen with
/// `ImageRenderer` into PNGs in that folder, then quits (#130): screenshots without Screen
/// Recording, from the made-up history when the run adds `-BSidesDemoHistory YES`.
enum StatisticsRender {
    static func renderIfAsked(history: PlayHistory, model: ConnectModel, library: LoadedLibrary) async {
        guard let path = UserDefaults.standard.string(forKey: "BSidesRenderStatistics"), !path.isEmpty
        else { return }
        let logger = Logger(subsystem: "com.silachev.bsides", category: "statistics")
        let folder = URL(filePath: path, directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // The made-up history is made in the background at launch.
        for _ in 0..<100 where history.plays.isEmpty {
            try? await Task.sleep(for: .milliseconds(100))
        }
        let plays = history.plays.filter { $0.isDemo == library.isDemo }
        let stats = ListeningStats(plays: plays, now: .now)
        // Its own covers: the window's store may still be the placeholder made before the library.
        let covers = CoverStore(library: model.library ?? UnreachableLibrary(), server: library.isDemo ? "demo" : "_")
        // Covers load before the render: ImageRenderer draws once, with what's there.
        var albums: [(ListeningStats.Ranked, Double)] = []
        for rankings in stats.rankings.values { albums += rankings.albums.prefix(5).map { ($0, 240) } }
        for year in stats.onThisDay { albums += year.albums.map { ($0, 52) } }
        for (album, size) in albums {
            if let shelf = StatsCover.shelfAlbum(album, in: library) {
                await covers.load(shelf, pixels: Int(size * 2))
            }
        }
        let shots: [(String, Double, ListeningStats.Period)] = [
            ("statistics-wide-30-days", 1_100, .month),
            ("statistics-narrow-30-days", 780, .month),
            ("statistics-wide-all-time", 1_100, .allTime),
            ("statistics-wide-7-days", 1_100, .week),
        ]
        for (name, width, period) in shots {
            let report = StatisticsReport(
                stats: stats, period: .constant(period), library: library, covers: covers,
                isEmpty: plays.isEmpty
            )
            .frame(width: width)
            .background(Palette.background)
            .environment(\.displayScale, 2)
            .environment(\.colorScheme, .light)
            let renderer = ImageRenderer(content: report)
            renderer.scale = 2
            guard let image = renderer.cgImage else {
                logger.error("Couldn't render \(name, privacy: .public)")
                continue
            }
            let url = folder.appending(path: name + ".png")
            if let destination = CGImageDestinationCreateWithURL(
                url as CFURL, UTType.png.identifier as CFString, 1, nil)
            {
                CGImageDestinationAddImage(destination, image, nil)
                CGImageDestinationFinalize(destination)
            }
            logger.notice(
                "Statistics rendered: \(url.path, privacy: .public) \(image.width)x\(image.height) from \(plays.count) plays")
        }
        NSApplication.shared.terminate(nil)
    }
}
#endif
