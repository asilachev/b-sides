#if os(macOS) && DEBUG
import BSidesKit
import SwiftUI
import os

/// `-BSidesSwitchBench YES` in a debug build times the Mac window's switches (#149): it walks the
/// views, the sorts, the sidebar's places, a few artists, genres and styles, a smart playlist and
/// a search, as clicks would, and logs for each how long the main thread took to show its first
/// frame and the worst stall in the second after. A run can't click from a script, and with
/// `-BSidesDemoCopies 84` it measures a 10,000-album library.
///
/// "First frame" is from the change to the next turn of the main run loop, which comes after
/// SwiftUI has updated, laid out and committed the frame; the drawing on the GPU isn't in it.
struct MacSwitchBench: ViewModifier {
    @Binding var section: SidebarItem?
    @Binding var artist: String?
    @Binding var tag: String?
    @Binding var order: AlbumOrder
    @Binding var viewMode: ShelfViewMode
    let selection: ShelfSelection
    /// Read when the bench runs, after the library has loaded.
    @Binding var browse: LibraryBrowse
    let playlists: PlaylistLibrary

    private static let log = Logger(subsystem: "com.silachev.bsides", category: "bench")
    private static let signposter = OSSignposter(subsystem: "com.silachev.bsides", category: "bench")

    func body(content: Content) -> some View {
        content.task {
            if let path = UserDefaults.standard.string(forKey: "TmpSnapshot") {
                try? await Task.sleep(for: .seconds(4))
                if let view = NSApp.windows.first(where: { $0.isVisible })?.contentView?.superview,
                    let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                    view.cacheDisplay(in: view.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
                }
            }
            guard UserDefaults.standard.bool(forKey: "BSidesSwitchBench") else { return }
            // Lets the library load and the first covers settle.
            try? await Task.sleep(for: .seconds(4))
            if let kind = UserDefaults.standard.string(forKey: "BSidesSwitchRepeat") {
                await repeatSwitch(kind)
            } else {
                await run()
            }
        }
    }

    /// `-BSidesSwitchRepeat sort|place|listen|artist|list|view` makes one switch back and forth
    /// 20 times, for a profile of that switch alone; `listen` goes from Listen, which has no shelf,
    /// to the Shelf and to Artists, to time a shelf built from nothing.
    private func repeatSwitch(_ kind: String) async {
        section = kind == "artist" ? .artists : .shelf
        viewMode = .shelf
        order = .artist
        try? await Task.sleep(for: .seconds(1))
        let artists = browse.artists
        for turn in 0..<20 {
            let even = turn.isMultiple(of: 2)
            _ = await Self.measure("\(kind) \(turn)") {
                switch kind {
                case "sort": order = even ? .year : .artist
                case "place": section = even ? .artists : .shelf
                case "tags": section = even ? .tags : .shelf
                case "listen": section = [SidebarItem.listen, .shelf, .listen, .artists][turn % 4]
                case "artist": artist = artists[even ? 1 : artists.count / 2].id
                case "list": viewMode = even ? .list : .shelf
                default: viewMode = even ? .grid : .shelf
                }
            }
        }
        Self.log.notice("Switch bench done")
    }

    private func run() async {
        var results: [String] = []
        func step(_ name: String, _ change: () -> Void) async {
            let result = await Self.measure(name, change)
            results.append(
                "\(name) | \(Int(result.firstFrame.rounded())) | \(Int(result.cpu.rounded())) | \(Int(result.stall.rounded()))")
        }

        section = .shelf
        viewMode = .shelf
        order = .artist
        try? await Task.sleep(for: .seconds(1))

        for mode in [ShelfViewMode.grid, .list, .shelf] {
            await step("view \(mode.rawValue)") { viewMode = mode }
        }
        for sort in [AlbumOrder.year, .dateAdded, .plays, .colour, .artist] {
            await step("sort \(sort.rawValue)") { order = sort }
        }
        viewMode = .grid
        try? await Task.sleep(for: .seconds(1))
        await step("grid sort year") { order = .year }
        await step("grid sort artist") { order = .artist }
        viewMode = .shelf
        try? await Task.sleep(for: .seconds(1))

        await step("place artists") { section = .artists }
        let artists = browse.artists
        let picks = [artists.dropFirst(1).first, artists.dropFirst(artists.count / 2).first, artists.last]
            .compactMap { $0 }
        for pick in picks {
            await step("artist \(pick.albumCount) albums") { artist = pick.id }
            checkStartsAtFirstAlbum(pick.id)
        }
        await step("artist sort year") { order = .year }
        await step("artist sort artist") { order = .artist }
        await step("artist view grid") { viewMode = .grid }
        await step("artist view shelf") { viewMode = .shelf }

        await step("place tags") { section = .tags }
        let tags = [browse.genres.first, browse.genres.last, browse.styles.first].compactMap { $0 }
        for pick in tags {
            await step("tag \(pick.albumCount) albums") { tag = pick.id }
            checkStartsAtFirstAlbum(pick.id)
        }

        if let smart = playlists.smart.first {
            await step("place smart playlist") { section = .smart(smart.id) }
        }
        await step("place shelf") { section = .shelf }

        for text in ["m", "mo", "moo", ""] {
            await step("search \"\(text)\"") { selection.search = text }
        }

        Self.log.notice(
            "Switch bench done (step | first frame ms | main-thread CPU ms | worst stall ms):\n\(results.joined(separator: "\n"), privacy: .public)")
    }

    /// Logs whether the shelf of a new choice starts from its first album, as it did when each
    /// choice was a new shelf (#149).
    private func checkStartsAtFirstAlbum(_ id: String) {
        let first = ShelfCache.shared.shelf(ShelfCache.shared.albums(of: id, in: browse), order: order).albums.first
        Self.log.notice(
            "Bench check \(id, privacy: .public): starts at its first album: \(selection.album?.id == first?.id)")
    }

    /// Times one change: to the first frame, in the wall clock's time and in the main thread's
    /// own CPU time, which other work on a busy Mac doesn't inflate; then the worst stall in the
    /// second after it.
    private static func measure(
        _ name: String, _ change: () -> Void
    ) async -> (firstFrame: Double, cpu: Double, stall: Double) {
        let clock = ContinuousClock()
        let state = signposter.beginInterval("switch", id: signposter.makeSignpostID(), "\(name, privacy: .public)")
        let start = clock.now
        let cpuStart = threadCPU()
        change()
        let (frame, cpuEnd) = await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume(returning: (clock.now, threadCPU())) }
        }
        signposter.endInterval("switch", state)
        let firstFrame = milliseconds(frame - start)
        let cpu = cpuEnd - cpuStart
        var stall = 0.0
        let end = clock.now + .seconds(1)
        while clock.now < end {
            let before = clock.now
            try? await Task.sleep(for: .milliseconds(5))
            stall = max(stall, milliseconds(clock.now - before - .milliseconds(5)))
        }
        log.notice(
            "Bench \(name, privacy: .public): first frame \(Int(firstFrame.rounded())) ms, cpu \(Int(cpu.rounded())) ms, stall \(Int(stall.rounded())) ms")
        return (firstFrame, cpu, stall)
    }

    private static func milliseconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) * 1000 + Double(duration.components.attoseconds) / 1e15
    }

    /// The calling thread's CPU time in milliseconds.
    nonisolated private static func threadCPU() -> Double {
        var time = timespec()
        clock_gettime(CLOCK_THREAD_CPUTIME_ID, &time)
        return Double(time.tv_sec) * 1000 + Double(time.tv_nsec) / 1e6
    }
}
#endif
