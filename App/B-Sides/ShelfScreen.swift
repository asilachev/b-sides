import BSidesKit
import SwiftUI

/// The Shelf tab: the title, the shelf and the selected album below it, laid out as the design's
/// frames `02 Shelf` (iPhone portrait), `03 Shelf · landscape` and `Mac · Shelf` (#13).
///
/// The sort control and the A–Z index come from #14; tap-to-turn (#15), shuffle and the album's
/// actions come with their own issues, and their places are left free.
struct ShelfScreen: View {
    let albums: [ShelfAlbum]
    let covers: CoverStore
    /// The shelf's order; `SortedShelf` sorts `albums` by it.
    @Binding var order: AlbumOrder
    /// The A–Z index, for an A–Z shelf; `nil` hides the bar and the letters.
    let index: ShelfIndex?

    /// The Mac window's: told the album in the middle whenever it changes, for the inspector.
    let onSelect: ((ShelfAlbum?) -> Void)?
    /// The Mac window's search field: the shelf rolls to the best match as it changes (#22).
    let search: String
    /// Whether the selected album shows under the shelf; the Mac hides it while the inspector
    /// shows the album.
    let showsCaption: Bool

    @State private var scroll: ShelfScroll
    /// The album in the middle when the sort changed, to keep it there in the new order.
    @State private var keepInMiddle: String?
    #if os(macOS)
    /// The pointer over the shelf, for the hover tip (#22).
    @State private var pointer: CGPoint?
    /// A trackpad scroll under way.
    @State private var wheel: ShelfWheel?
    /// A smooth-scrolling mouse's deltas, until they add up to a record.
    @State private var wheelNotches = 0.0
    @FocusState private var isFocused: Bool
    #endif

    /// - Parameters:
    ///   - position: the album in the middle at first.
    ///   - fling: a speed in records a second to roll at two seconds after launch, as if
    ///     flung: debug builds use it to show a fling, since the simulator can't be swiped from
    ///     a script.
    init(
        albums: [ShelfAlbum], covers: CoverStore, order: Binding<AlbumOrder>, index: ShelfIndex?,
        position: Double = 0, fling: Double = 0,
        search: String = "", showsCaption: Bool = true, onSelect: ((ShelfAlbum?) -> Void)? = nil
    ) {
        self.albums = albums
        self.covers = covers
        _order = order
        self.index = index
        self.search = search
        self.showsCaption = showsCaption
        self.onSelect = onSelect
        launchFling = fling
        let last = Double(max(albums.count - 1, 0))
        _scroll = State(initialValue: ShelfScroll(mode: .resting(min(max(position, 0), last))))
    }

    private let launchFling: Double

    var body: some View {
        GeometryReader { proxy in
            let layout = ShelfLayout(size: proxy.size)
            let geometry = ShelfGeometry(recordHeight: layout.recordHeight, falloff: layout.falloff)
            TimelineView(.animation(paused: !scroll.isMoving)) { context in
                let position = scroll.position(at: context.date)
                content(layout: layout, geometry: geometry, position: position, size: proxy.size)
            }
        }
        .background(Palette.background.ignoresSafeArea())
        .environment(\.colorScheme, .light)
        .onChange(of: order) {
            // The album that was in the middle stays there, wherever the new order files it.
            if let id = keepInMiddle, let index = albums.firstIndex(where: { $0.id == id }) {
                scroll.mode = .resting(Double(index))
            }
            keepInMiddle = nil
        }
        .onChange(of: search) {
            // Rolls to the best match as the user types (#22); the full search is #21.
            let rows = albums.map { (artist: $0.artist, title: $0.title) }
            if let match = ShelfSearch.bestMatch(search, in: rows) {
                jump(toAlbum: match)
            }
        }
        #if DEBUG
        .task {
            // `-BSidesJumpLetter <letter>` in a debug build jumps two seconds after launch, as a
            // tap on the A–Z bar would: the simulator can't be tapped from a script.
            guard let letter = UserDefaults.standard.string(forKey: "BSidesJumpLetter") else { return }
            try? await Task.sleep(for: .seconds(2))
            jump(to: letter)
        }
        #endif
        .task {
            guard launchFling != 0 else { return }
            try? await Task.sleep(for: .seconds(2))
            let from = scroll.position(at: .now)
            scroll.mode = .flinging(ShelfFling(from: from, velocity: launchFling, count: albums.count), start: .now)
        }
        .task(id: scroll.motionStart) {
            // Puts the shelf to rest when a fling or a jump is over, so the timeline stops ticking.
            guard let start = scroll.motionStart, let end = scroll.motionEnd else { return }
            let left = end.duration - Date.now.timeIntervalSince(start)
            if left > 0 {
                try? await Task.sleep(for: .seconds(left))
            }
            if scroll.motionStart == start {
                scroll.mode = .resting(end.target)
            }
        }
    }

    @ViewBuilder
    private func content(layout: ShelfLayout, geometry: ShelfGeometry, position: Double, size: CGSize) -> some View {
        let selected = albums.isEmpty ? nil : albums[ShelfScroll.index(of: position, count: albums.count)]
        switch layout.kind {
        case .portrait:
            VStack(spacing: 0) {
                HStack(alignment: .bottom) {
                    header
                    Spacer(minLength: 12)
                    sortControl
                }
                .padding(.horizontal, 20)
                .padding(.top, 6)
                shelf(geometry: geometry, position: position, height: layout.shelfHeight, width: size.width)
                // The A–Z bar's row, under the shelf as in the frame; empty when the shelf isn't
                // A–Z, so the caption stays put.
                VStack {
                    if let index {
                        ShelfAZBar(index: index, current: index.letter(at: selectedIndex(at: position))) { letter in
                            jump(to: letter)
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 9)
                    }
                }
                .frame(height: layout.barHeight, alignment: .top)
                if let selected, showsCaption {
                    PortraitCaption(album: selected)
                }
                Spacer(minLength: 0)
            }
            .onChange(of: selected?.id, initial: true) { onSelect?(selected) }
        case .landscape:
            VStack(spacing: 0) {
                Color.clear.frame(height: 40)
                shelf(geometry: geometry, position: position, height: layout.shelfHeight, width: size.width, spineLetters: true)
                if let selected {
                    LandscapeCaption(album: selected)
                        .frame(height: 25)
                }
                Spacer(minLength: 0)
            }
            .ignoresSafeArea(edges: .horizontal)
            .overlay(alignment: .topLeading) {
                // The sort chips over the shelf's top-left corner (frame `03 Shelf · landscape`).
                ShelfSortChips(order: sortBinding)
                    .padding(.top, 12)
            }
        }
    }

    /// The sort button in portrait on the iPhone, the chips on the Mac (frames `02 Shelf` and
    /// `Mac · Shelf`).
    @ViewBuilder
    private var sortControl: some View {
        #if os(macOS)
        ShelfSortChips(order: sortBinding)
            .padding(.bottom, 4)
        #else
        ShelfSortButton(order: sortBinding)
            .padding(.bottom, 4)
        #endif
    }

    /// The order, noting the album in the middle before it changes, to keep it there.
    private var sortBinding: Binding<AlbumOrder> {
        Binding {
            order
        } set: { newOrder in
            guard newOrder != order else { return }
            if !albums.isEmpty {
                keepInMiddle = albums[selectedIndex(at: scroll.position(at: .now))].id
            }
            order = newOrder
        }
    }

    private func selectedIndex(at position: Double) -> Int {
        ShelfScroll.index(of: position, count: albums.count)
    }

    /// Rolls the shelf to the first album of `letter` (docs/design.md → The shelf → The A–Z index).
    private func jump(to letter: String) {
        guard let target = index?.target(for: letter) else { return }
        jump(toAlbum: target)
    }

    private func jump(toAlbum target: Int) {
        let from = scroll.position(at: .now)
        scroll.mode = .jumping(ShelfJump(from: from, to: Double(target)), start: .now)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(albums.count.formatted()) ALBUMS · \(order.name.uppercased())")
                .font(Typeface.mono(9.5, weight: .medium))
                .tracking(0.8)
                .foregroundStyle(Palette.ink3)
            Text("Shelf")
                .font(Typeface.display(42))
                .tracking(-0.8)
                .foregroundStyle(Palette.ink)
        }
    }

    /// - Parameter spineLetters: whether the A–Z index shows as letters under the spines, as in
    ///   landscape on the iPhone; portrait and the Mac have the bar instead.
    private func shelf(
        geometry: ShelfGeometry, position: Double, height: Double, width: Double, spineLetters: Bool = false
    ) -> some View {
        let h = geometry.recordHeight
        let pointsPerRecord = ShelfDrag.pointsPerRecord(geometry)
        return ZStack {
            ShelfView(albums: albums, geometry: geometry, position: position, covers: covers)
            if let index, spineLetters {
                ShelfSpineLetters(index: index, geometry: geometry, position: position) { target in
                    jump(toAlbum: target)
                }
            }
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
        /// Rolling to an album the A–Z index picked (#14).
        case jumping(ShelfJump, start: Date)
    }

    var mode: Mode

    /// Whether the shelf moves on its own, so the timeline has to tick.
    var isMoving: Bool { motionStart != nil }

    /// When the fling or the jump began.
    var motionStart: Date? {
        switch mode {
        case .flinging(_, let start), .jumping(_, let start): start
        case .resting, .dragging: nil
        }
    }

    /// How long the fling or the jump lasts, and where it comes to rest.
    var motionEnd: (duration: Double, target: Double)? {
        switch mode {
        case .flinging(let fling, _): (fling.duration, fling.target)
        case .jumping(let jump, _): (jump.duration, jump.target)
        case .resting, .dragging: nil
        }
    }

    func position(at date: Date) -> Double {
        switch mode {
        case .resting(let position): position
        case .dragging(_, let current): current
        case .flinging(let fling, let start): fling.position(at: date.timeIntervalSince(start))
        case .jumping(let jump, let start): jump.position(at: date.timeIntervalSince(start))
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
