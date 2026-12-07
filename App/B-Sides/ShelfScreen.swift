import BSidesKit
import SwiftUI

/// The Shelf tab: the title, the shelf and the selected album below it, laid out as the design's
/// frames `02 Shelf` (iPhone portrait), `03 Shelf · landscape` and `Mac · Shelf` (#13).
///
/// The A–Z bar (#14), tap-to-turn (#15), the sort and shuffle buttons and the album's actions
/// come with their own issues; their places are left free.
struct ShelfScreen: View {
    let albums: [ShelfAlbum]
    let covers: CoverStore
    /// Plays the album in the middle (#43).
    let onPlay: ((ShelfAlbum) -> Void)?

    @State private var scroll: ShelfScroll

    /// - Parameters:
    ///   - position: the album in the middle at first.
    ///   - fling: a speed in records a second to roll at two seconds after launch, as if
    ///     flung: debug builds use it to show a fling, since the simulator can't be swiped from
    ///     a script.
    ///   - onPlay: what the Play button under the shelf does; no button without it.
    init(
        albums: [ShelfAlbum], covers: CoverStore, position: Double = 0, fling: Double = 0,
        onPlay: ((ShelfAlbum) -> Void)? = nil
    ) {
        self.albums = albums
        self.covers = covers
        self.onPlay = onPlay
        launchFling = fling
        let last = Double(max(albums.count - 1, 0))
        _scroll = State(initialValue: ShelfScroll(mode: .resting(min(max(position, 0), last))))
    }

    private let launchFling: Double

    var body: some View {
        GeometryReader { proxy in
            let layout = ShelfLayout(size: proxy.size)
            let geometry = ShelfGeometry(recordHeight: layout.recordHeight, falloff: layout.falloff)
            TimelineView(.animation(paused: !scroll.isFlinging)) { context in
                let position = scroll.position(at: context.date)
                content(layout: layout, geometry: geometry, position: position, size: proxy.size)
            }
        }
        .background(Palette.background.ignoresSafeArea())
        .environment(\.colorScheme, .light)
        .task {
            guard launchFling != 0 else { return }
            try? await Task.sleep(for: .seconds(2))
            let from = scroll.position(at: .now)
            scroll.mode = .flinging(ShelfFling(from: from, velocity: launchFling, count: albums.count), start: .now)
        }
        .task(id: scroll.flingStart) {
            // Puts the shelf to rest when a fling is over, so the timeline stops ticking.
            guard case .flinging(let fling, let start) = scroll.mode else { return }
            let left = fling.duration - Date.now.timeIntervalSince(start)
            if left > 0 {
                try? await Task.sleep(for: .seconds(left))
            }
            if case .flinging(_, let current) = scroll.mode, current == start {
                scroll.mode = .resting(fling.target)
            }
        }
    }

    @ViewBuilder
    private func content(layout: ShelfLayout, geometry: ShelfGeometry, position: Double, size: CGSize) -> some View {
        let selected = albums.isEmpty ? nil : albums[ShelfScroll.index(of: position, count: albums.count)]
        switch layout.kind {
        case .portrait:
            VStack(spacing: 0) {
                header
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)
                    .padding(.top, 6)
                shelf(geometry: geometry, position: position, height: layout.shelfHeight, width: size.width)
                // The A–Z bar's row (#14).
                Color.clear.frame(height: layout.barHeight)
                if let selected {
                    PortraitCaption(album: selected)
                    if let onPlay {
                        ShelfPlayButton(album: selected, play: onPlay)
                    }
                }
                Spacer(minLength: 0)
            }
        case .landscape:
            VStack(spacing: 0) {
                Color.clear.frame(height: 40)
                shelf(geometry: geometry, position: position, height: layout.shelfHeight, width: size.width)
                if let selected {
                    LandscapeCaption(album: selected)
                        .frame(height: 25)
                }
                Spacer(minLength: 0)
            }
            .ignoresSafeArea(edges: .horizontal)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(albums.count.formatted()) ALBUMS · A–Z BY ARTIST")
                .font(Typeface.mono(9.5, weight: .medium))
                .tracking(0.8)
                .foregroundStyle(Palette.ink3)
            Text("Shelf")
                .font(Typeface.display(42))
                .tracking(-0.8)
                .foregroundStyle(Palette.ink)
        }
    }

    private func shelf(geometry: ShelfGeometry, position: Double, height: Double, width: Double) -> some View {
        let h = geometry.recordHeight
        let pointsPerRecord = ShelfDrag.pointsPerRecord(geometry)
        return ZStack {
            ShelfView(albums: albums, geometry: geometry, position: position, covers: covers)
            // The accent dot under the middle record, 7 pt below its foot.
            Circle()
                .fill(Palette.accent)
                .frame(width: 5, height: 5)
                .offset(y: h / 2 + 9.5)
        }
        .frame(width: width, height: height)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    let start: Double
                    if case .dragging(let from, _) = scroll.mode {
                        start = from
                    } else {
                        // A touch catches the shelf where it is, even mid-fling.
                        start = scroll.position(at: .now)
                    }
                    let current = ShelfDrag.position(
                        from: start, translation: value.translation.width,
                        pointsPerRecord: pointsPerRecord, count: albums.count)
                    scroll.mode = .dragging(start: start, current: current)
                }
                .onEnded { value in
                    let from = scroll.position(at: .now)
                    let velocity = -value.velocity.width / pointsPerRecord
                    scroll.mode = .flinging(ShelfFling(from: from, velocity: velocity, count: albums.count), start: .now)
                }
        )
        .accessibilityElement()
        .accessibilityLabel("Shelf")
        .accessibilityValue(accessibilityValue(at: position))
        .accessibilityAdjustableAction { direction in
            let index = ShelfScroll.index(of: position, count: albums.count)
            let next = direction == .increment ? index + 1 : index - 1
            scroll.mode = .resting(Double(min(max(next, 0), max(albums.count - 1, 0))))
        }
    }

    private func accessibilityValue(at position: Double) -> String {
        guard !albums.isEmpty else { return "Empty" }
        let album = albums[ShelfScroll.index(of: position, count: albums.count)]
        return "\(album.title), \(album.artist)"
    }
}

/// Where the shelf is: at rest, under a finger, or rolling on after it.
struct ShelfScroll {
    enum Mode {
        case resting(Double)
        case dragging(start: Double, current: Double)
        case flinging(ShelfFling, start: Date)
    }

    var mode: Mode

    var isFlinging: Bool {
        if case .flinging = mode { true } else { false }
    }

    var flingStart: Date? {
        if case .flinging(_, let start) = mode { start } else { nil }
    }

    func position(at date: Date) -> Double {
        switch mode {
        case .resting(let position): position
        case .dragging(_, let current): current
        case .flinging(let fling, let start): fling.position(at: date.timeIntervalSince(start))
        }
    }

    /// The album in the middle: the nearest whole record, inside the shelf.
    static func index(of position: Double, count: Int) -> Int {
        min(max(Int(position.rounded()), 0), max(count - 1, 0))
    }
}

/// The record height, falloff and rows for the window's shape (docs/design.md → The shelf:
/// "iPhone portrait (record height 270 pt) …, landscape (200 pt) … and the Mac (232 pt)").
struct ShelfLayout {
    enum Kind { case portrait, landscape }

    let kind: Kind
    let recordHeight: Double
    let falloff: Double
    /// The shelf's own height: the records with room for the floor and the dot.
    let shelfHeight: Double
    /// The A–Z bar's row below the shelf (#14).
    let barHeight: Double

    init(size: CGSize) {
        #if os(macOS)
        kind = .portrait
        recordHeight = 232
        falloff = size.width > 1_000 ? ShelfGeometry.wideFalloff : ShelfGeometry.standardFalloff
        #else
        let landscape = size.width > size.height
        kind = landscape ? .landscape : .portrait
        recordHeight = landscape ? 200 : 270
        falloff = ShelfGeometry.standardFalloff
        #endif
        // From the frames: 340 pt for 270, 250 pt for 200.
        shelfHeight = kind == .landscape ? 1.25 * recordHeight : 1.26 * recordHeight
        barHeight = kind == .landscape ? 0 : 52
    }
}

/// The selected album under the portrait shelf: artist, title, then year, genre and tracks.
private struct PortraitCaption: View {
    let album: ShelfAlbum

    var body: some View {
        VStack(spacing: 2) {
            Text(album.artist)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Palette.accent)
            Text(album.title)
                .font(Typeface.display(38))
                .tracking(-0.8)
                .foregroundStyle(Palette.ink)
            Text(CaptionText.meta(album, withGenre: true))
                .font(Typeface.mono(10, weight: .medium))
                .tracking(0.8)
                .foregroundStyle(Palette.ink2)
                .padding(.top, 2)
        }
        .lineLimit(1)
        .multilineTextAlignment(.center)
        .padding(.horizontal, 20)
        .padding(.top, 8)
    }
}

/// The selected album on one line under the landscape shelf.
private struct LandscapeCaption: View {
    let album: ShelfAlbum

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(album.title)
                .font(Typeface.display(24))
                .tracking(-0.8)
                .foregroundStyle(Palette.ink)
            Text(album.artist)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Palette.accent)
            Text(CaptionText.meta(album, withGenre: false))
                .font(Typeface.mono(9.5, weight: .medium))
                .tracking(0.8)
                .foregroundStyle(Palette.ink3)
        }
        .lineLimit(1)
    }
}

enum CaptionText {
    /// "1994 · TRIP-HOP · 11 TRACKS", leaving out what the album doesn't have.
    static func meta(_ album: ShelfAlbum, withGenre: Bool) -> String {
        var parts: [String] = []
        if let year = album.year { parts.append(String(year)) }
        if withGenre, let genre = album.genre { parts.append(genre.uppercased()) }
        if let tracks = album.trackCount { parts.append(tracks == 1 ? "1 TRACK" : "\(tracks) TRACKS") }
        return parts.joined(separator: " · ")
    }
}

/// The design's colours (docs/design.md → Look), light scheme.
enum Palette {
    static let background = Color(red: 0xF2 / 255, green: 0xF3 / 255, blue: 0xF4 / 255)
    static let ink = Color(red: 0x0E / 255, green: 0x0F / 255, blue: 0x12 / 255)
    static let ink2 = Color(red: 0x5B / 255, green: 0x60 / 255, blue: 0x6A / 255)
    static let ink3 = Color(red: 0x9A / 255, green: 0x9F / 255, blue: 0xA8 / 255)
    /// Dummy blue: the accent until it follows the playing album's colour.
    static let accent = Color(red: 0x1F / 255, green: 0x45 / 255, blue: 0xC2 / 255)
}

/// The design's faces. Fira Sans Extra Condensed and IBM Plex Mono aren't bundled yet, so these
/// fall back to the system's condensed and monospaced faces.
enum Typeface {
    static func display(_ size: Double) -> Font {
        .system(size: size, weight: .heavy).width(.condensed)
    }

    static func mono(_ size: Double, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
}
