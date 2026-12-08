import BSidesKit
import SwiftUI
import os

/// The Shelf tab: the title, the shelf and the selected album below it, laid out as the design's
/// frames `02 Shelf` (iPhone portrait), `03 Shelf · landscape` and `Mac · Shelf` (#13).
///
/// The sort control and the A–Z index come from #14; opening the record (#15), shuffle and the
/// album's actions come with their own issues, and their places are left free.
struct ShelfScreen: View {
    let albums: [ShelfAlbum]
    /// The albums as the Mac's list view shows them, in the same order (#108); empty on the
    /// iPhone.
    let rows: [AlbumRow]
    let covers: CoverStore
    /// The shelf's order; `SortedShelf` sorts `albums` by it.
    @Binding var order: AlbumOrder
    /// The A–Z index, for an A–Z shelf; `nil` hides the bar and the letters.
    let index: ShelfIndex?
    /// Plays the album in the middle (#43).
    let onPlay: ((ShelfAlbum) -> Void)?
    /// The title over the shelf: "Shelf", or on the Mac an artist's name or a genre's (#107).
    let title: String
    /// The albums' names folded for the search field, in their order (#149).
    let search: ShelfSearch.Index?
    /// Which part of the library this is, such as an artist's id on the Mac; a new part starts
    /// from its first album (#149).
    let part: String?

    /// What the Mac window shares with the shelf: the album in the middle, for the inspector,
    /// and the search field's text (#22). `nil` on the iPhone.
    let selection: ShelfSelection?

    @State private var scroll: ShelfScroll
    /// With Reduce Motion the shelf doesn't roll on its own: a jump, a key, a click or a fling
    /// lands at once, and only a finger turns the records (#85).
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
    /// The Mac's view: the shelf, the grid or the list (#108).
    @AppStorage(ShelfViewMode.defaultsKey, store: StorageLocation.defaults) private var viewMode: ShelfViewMode = .shelf
    /// The list view's column sort, saved as `AlbumListSort.savedValue`; empty for the shelf's
    /// order (#108).
    @AppStorage(AlbumListSort.defaultsKey, store: StorageLocation.defaults) private var listSortValue = ""
    #endif

    /// - Parameters:
    ///   - position: the album in the middle at first.
    ///   - fling: a speed in records a second to roll at two seconds after launch, as if
    ///     flung: debug builds use it to show a fling, since the simulator can't be swiped from
    ///     a script.
    ///   - onPlay: what the Play button under the shelf does; no button without it.
    init(
        albums: [ShelfAlbum], rows: [AlbumRow] = [], covers: CoverStore, order: Binding<AlbumOrder>, index: ShelfIndex?,
        position: Double = 0, fling: Double = 0, onPlay: ((ShelfAlbum) -> Void)? = nil,
        selection: ShelfSelection? = nil, title: String = "Shelf", search: ShelfSearch.Index? = nil,
        part: String? = nil
    ) {
        self.albums = albums
        self.title = title
        self.search = search
        self.part = part
        self.rows = rows
        self.covers = covers
        _order = order
        self.index = index
        self.onPlay = onPlay
        self.selection = selection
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
            #if DEBUG && os(macOS)
            // The shelf's size in the window, for checking a run's layout without a screenshot
            // (#95, #104): the area, the record height and the grid under the shelf.
            .onChange(of: macLayoutSummary(layout: layout, size: proxy.size), initial: true) { _, summary in
                Logger(subsystem: "com.silachev.bsides", category: "mac").notice("Shelf layout: \(summary, privacy: .public)")
            }
            #endif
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
        .onChange(of: part) {
            // Another artist or genre on the Mac: from its first album, at once (#149).
            scroll.mode = .resting(0)
        }
        .onChange(of: selection?.search) {
            // Rolls to the best match as the user types (#22); the full search is #21.
            // The folded names are kept with the shelf, so a key doesn't fold them all (#149).
            let index = search ?? ShelfSearch.Index(albums.map { (artist: $0.artist, title: $0.title) })
            if let search = selection?.search, let match = index.bestMatch(search) {
                jump(toAlbum: match)
            }
        }
        #if os(macOS)
        .onChange(of: selection?.key) {
            // A key from the menus (#96): ← and → roll a record, Return plays the middle album.
            guard let key = selection?.key else { return }
            selection?.key = nil
            switch key.action {
            case .roll(let step): roll(by: step)
            case .play: playMiddle()
            }
        }
        .onChange(of: selection?.focusRequests) { isFocused = true }
        // The list's table keeps its own keys: the focus the shelf or the grid had doesn't follow
        // into it, whatever the focus state was left at when the view switched, so Space there
        // plays or pauses rather than opening the album card (#151).
        .onChange(of: isFocused && viewMode != .list, initial: true) { _, focused in
            if selection?.isFocused != focused { selection?.isFocused = focused }
        }
        #endif
        .onChange(of: selection?.rollTo, initial: true) {
            // "Go to Current Song" (#86): rolls to the album with the A–Z bar's roll; the album
            // in the middle is the selected one. Cleared once taken, so it rolls once.
            guard let request = selection?.rollTo else { return }
            selection?.rollTo = nil
            if let target = ShelfPlaying.index(of: request.albumID, near: request.index, in: albums.map(\.id)) {
                jump(toAlbum: target)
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
        #if os(macOS)
        .task {
            // `-BSidesView grid|list|shelf` in a debug build opens that view, and
            // `-BSidesSelect <index>` selects an album two seconds later, as a click would (#108).
            if let view = UserDefaults.standard.string(forKey: "BSidesView").flatMap(ShelfViewMode.init) {
                viewMode = view
            }
            // `-BSidesListSort plays.descending` sorts the list by a column, as a click would.
            if let sort = UserDefaults.standard.string(forKey: "BSidesListSort") {
                listSortValue = sort
            }
            let select = UserDefaults.standard.integer(forKey: "BSidesSelect")
            guard select > 0 else { return }
            try? await Task.sleep(for: .seconds(2))
            jump(toAlbum: min(select, max(albums.count - 1, 0)))
        }
        .onChange(of: viewMode, initial: true) { _, mode in
            // The view, for checking a run without a screenshot (#108).
            Logger(subsystem: "com.silachev.bsides", category: "mac")
                .notice("Main area: \(mode.rawValue, privacy: .public), \(albums.count) albums, list sort \(listSortValue.isEmpty ? "shelf" : listSortValue, privacy: .public)")
        }
        #endif
        #endif
        .task {
            guard launchFling != 0 else { return }
            try? await Task.sleep(for: .seconds(2))
            let from = scroll.position(at: .now)
            roll(ShelfFling(from: from, velocity: launchFling, count: albums.count))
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
            #if os(macOS)
            macContent(layout: layout, geometry: geometry, position: position, size: size)
                .onChange(of: selected?.id, initial: true) {
                    if let selection, selection.album?.id != selected?.id { selection.album = selected }
                }
            #else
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
                if let selected {
                    PortraitCaption(album: selected)
                    if let onPlay {
                        HStack(spacing: 14) {
                            ShelfPlayButton(album: selected, play: onPlay)
                            // Download for offline (#23).
                            AlbumDownloadButton(album: selected, size: 34)
                                .padding(.top, 12)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .onChange(of: selected?.id, initial: true) {
                if let selection, selection.album?.id != selected?.id { selection.album = selected }
            }
            #endif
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

    #if os(macOS)
    /// The Mac's main area as the frame `Mac · Shelf` lays it out (#104): the header, the shelf,
    /// the A–Z rail, and under them a grid of the albums around the middle one, which takes the
    /// rest of the height so the window has no empty band (#95). The middle album's title and
    /// artist show in its card, in the hover tip and in the inspector, so there's no caption.
    @ViewBuilder
    private func macContent(layout: ShelfLayout, geometry: ShelfGeometry, position: Double, size: CGSize) -> some View {
        let middle = selectedIndex(at: position)
        VStack(spacing: 0) {
            // In a narrow main area the chips go under the title rather than being squeezed
            // into a blank pill (`MacWindowSize.headerStacks`, #201).
            Group {
                if MacWindowSize.headerStacks(mainAreaWidth: size.width) {
                    VStack(alignment: .leading, spacing: 8) {
                        header
                        sortControl
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    HStack(alignment: .bottom) {
                        header
                        Spacer(minLength: 12)
                        sortControl
                    }
                }
            }
            .padding(.horizontal, ShelfLayout.macMargin)
            .padding(.top, ShelfLayout.macHeaderTop)
            switch viewMode {
            case .shelf:
                shelf(geometry: geometry, position: position, height: layout.shelfHeight, width: size.width)
                    // The shelf ends at the main area's edges: records further out would pass
                    // under the sidebar's glass and blur there (#95).
                    .clipped()
                VStack {
                    if let index {
                        ShelfAZBar(index: index, current: index.letter(at: middle)) { letter in
                            jump(to: letter)
                        }
                        .padding(.horizontal, ShelfLayout.macMargin)
                    }
                }
                .frame(height: layout.barHeight, alignment: .top)
                ShelfAlbumGrid(
                    albums: albums, covers: covers, middle: middle,
                    letter: index?.letter(at: middle),
                    select: { jump(toAlbum: $0) },
                    play: onPlay
                )
                .padding(.horizontal, ShelfLayout.macMargin)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            case .grid:
                MacAlbumGridView(
                    albums: albums, covers: covers, index: index, selected: middle,
                    select: { scroll.mode = .resting(Double($0)) },
                    play: onPlay, focus: $isFocused)
                    .padding(.top, 10)
            case .list:
                MacAlbumList(
                    rows: rows, selectedID: albums.isEmpty ? nil : albums[middle].id,
                    select: { id in
                        if let index = albums.firstIndex(where: { $0.id == id }) {
                            scroll.mode = .resting(Double(index))
                        }
                    },
                    play: { id in
                        if let album = albums.first(where: { $0.id == id }) { onPlay?(album) }
                    },
                    album: { id in albums.first { $0.id == id } },
                    sort: listSort)
                    .padding(.top, 14)
            }
        }
    }

    /// The list's column sort; `nil` for the shelf's order (#108).
    private var listSort: Binding<AlbumListSort?> {
        Binding {
            AlbumListSort(savedValue: listSortValue)
        } set: { sort in
            listSortValue = sort?.savedValue ?? ""
        }
    }

    #if DEBUG
    private func macLayoutSummary(layout: ShelfLayout, size: CGSize) -> String {
        "area \(Int(size.width))×\(Int(size.height)), record \(Int(layout.recordHeight)), shelf \(Int(layout.shelfHeight))"
    }
    #endif
    #endif

    /// The sort button in portrait on the iPhone, the chips on the Mac (frames `02 Shelf` and
    /// `Mac · Shelf`).
    @ViewBuilder
    private var sortControl: some View {
        #if os(macOS)
        HStack(spacing: 10) {
            // While the list is sorted by a column, no chip is filled: a click on one goes back
            // to the shelf's order (#108).
            ShelfMacSortChips(order: sortBinding, isActive: viewMode != .list || listSortValue.isEmpty)
            ShelfMacViewSwitch(mode: $viewMode)
        }
        // The chips keep their labels in a narrow window, and go under the title when they don't
        // fit beside it (#201: at 900 pt they were squeezed into a blank black pill).
        .fixedSize()
        .padding(.bottom, 6)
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
            #if os(macOS)
            // A chip takes the list back to the shelf's order, even the chip already chosen.
            listSortValue = ""
            #endif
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
        if reduceMotion || !rollsShelf {
            scroll.mode = .resting(Double(target))
            return
        }
        let from = scroll.position(at: .now)
        scroll.mode = .jumping(ShelfJump(from: from, to: Double(target)), start: .now)
    }

    /// Lets the shelf glide on after a finger or a trackpad, or, with Reduce Motion, puts it
    /// straight on the record the glide would land on.
    private func roll(_ fling: ShelfFling) {
        scroll.mode = reduceMotion ? .resting(fling.target) : .flinging(fling, start: .now)
    }

    /// Whether the shelf shows, so a jump rolls it; the grid and the list move their selection
    /// at once (#108).
    private var rollsShelf: Bool {
        #if os(macOS)
        viewMode == .shelf
        #else
        true
        #endif
    }

    /// The order the header's line reads: the sort chips', or the list's column (#108).
    private var orderName: String {
        #if os(macOS)
        if viewMode == .list, let sort = AlbumListSort(savedValue: listSortValue) {
            return "By \(sort.column.name) \(sort.ascending ? "↑" : "↓")"
        }
        #endif
        return order.name
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(albums.count.formatted()) ALBUMS · \(orderName.uppercased())")
                .font(Typeface.mono(9.5, weight: .medium))
                .tracking(0.8)
                .foregroundStyle(Palette.ink3)
            Text(title)
                .font(Typeface.display(42))
                .lineLimit(1)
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
            // The dot under the middle record, 7 pt below its foot, in ink (#102).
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
                    #if os(macOS)
                    isFocused = true
                    #endif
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
                    #if os(macOS)
                    // A click on a record that isn't in the middle rolls it there (#22).
                    if abs(value.translation.width) < 3, abs(value.translation.height) < 3,
                        let hit = record(at: value.startLocation, geometry: geometry, width: width, height: height),
                        hit != ShelfScroll.index(of: scroll.position(at: .now), count: albums.count)
                    {
                        jump(toAlbum: hit)
                        return
                    }
                    #endif
                    let from = scroll.position(at: .now)
                    let velocity = -value.velocity.width / pointsPerRecord
                    roll(ShelfFling(from: from, velocity: velocity, count: albums.count))
                }
        )
        #if os(macOS)
        .onContinuousHover { phase in
            switch phase {
            case .active(let location): pointer = location
            case .ended: pointer = nil
            }
        }
        .background {
            ScrollWheelMonitor { event in
                scrolled(event, pointsPerRecord: pointsPerRecord)
            }
        }
        // A right-click on a record offers Play and its download (#150): the record under the
        // pointer, or the middle one when the menu opens from the keyboard.
        .contextMenu {
            if let album = menuAlbum(geometry: geometry, width: width, height: height) {
                AlbumContextMenu(album: album, play: onPlay)
            }
        }
        .focusable()
        .focused($isFocused)
        .focusEffectDisabled()
        .onKeyPress(.leftArrow) {
            roll(by: -1)
            return .handled
        }
        .onKeyPress(.rightArrow) {
            roll(by: 1)
            return .handled
        }
        .onKeyPress(.return) {
            playMiddle()
            return .handled
        }
        .task {
            // The focus moves once the shelf is on screen: moving it while the shelf is first
            // laid out held up that frame by a few tens of milliseconds (#156).
            await Task.yield()
            isFocused = true
        }
        #endif
        .accessibilityElement()
        .accessibilityLabel("Shelf")
        .accessibilityValue(accessibilityValue(at: position))
        #if os(macOS)
        // VoiceOver's actions on the shelf: Return's Play Album, which it couldn't reach before
        // (HIG → Accessibility: custom views offer their actions, #201). The iPhone's shelf has
        // its own Play button under it.
        .accessibilityAction(named: "Play Album") { playMiddle() }
        #endif
        // For the Mac's UI tests (#71), which click, hover and scroll on it.
        .accessibilityIdentifier("shelf")
        .accessibilityAdjustableAction { direction in
            let index = ShelfScroll.index(of: position, count: albums.count)
            let next = direction == .increment ? index + 1 : index - 1
            scroll.mode = .resting(Double(min(max(next, 0), max(albums.count - 1, 0))))
        }
        #if os(macOS) && DEBUG
        // The middle album as text the UI tests can read (#71): XCUITest sees the shelf's
        // accessibility value as empty on the Mac. Only under `-BSidesUITesting YES`.
        .overlay(alignment: .bottomLeading) {
            if UserDefaults.standard.bool(forKey: "BSidesUITesting") {
                Text(accessibilityValue(at: position))
                    .font(.system(size: 1))
                    .foregroundStyle(.clear)
                    .accessibilityIdentifier("shelf.middle")
                    .allowsHitTesting(false)
            }
        }
        #endif
        #if os(macOS)
        // Outside the shelf's accessibility element, so the tip reads as its own text, for
        // VoiceOver and the UI tests (#71); it takes no clicks either way.
        .overlay(alignment: .topLeading) {
            hoverTip(geometry: geometry, position: position, width: width, height: height)
        }
        #endif
    }

    #if os(macOS)
    /// The album under the pointer, in a dark tip beside it (frame `Mac · Shelf` → Mac Hover Tip):
    /// its title, then the artist, the year and what a click or Space does. Hidden while the
    /// shelf is dragged.
    @ViewBuilder
    private func hoverTip(geometry: ShelfGeometry, position: Double, width: Double, height: Double) -> some View {
        if let pointer, !scroll.isDragging,
            let hit = record(at: pointer, geometry: geometry, width: width, height: height, position: position)
        {
            let isMiddle = hit == ShelfScroll.index(of: position, count: albums.count)
            ShelfHoverTip(album: albums[hit], isMiddle: isMiddle)
                .fixedSize()
                // 18 pt right of and 14 pt below the pointer, as in the frame; to its left near
                // the right edge, so it stays in the window.
                .alignmentGuide(.leading) { tip in
                    pointer.x + 18 + tip.width > width ? -(pointer.x - 18 - tip.width) : -(pointer.x + 18)
                }
                .alignmentGuide(.top) { _ in -(pointer.y + 14) }
                .allowsHitTesting(false)
        }
    }

    /// The album a context menu on the shelf is for: the record under the pointer, else the
    /// middle one.
    private func menuAlbum(geometry: ShelfGeometry, width: Double, height: Double) -> ShelfAlbum? {
        guard !albums.isEmpty else { return nil }
        if let pointer, let hit = record(at: pointer, geometry: geometry, width: width, height: height) {
            return albums[hit]
        }
        return albums[ShelfScroll.index(of: scroll.position(at: .now), count: albums.count)]
    }

    /// The record under `point`, in the shelf's own coordinates.
    private func record(
        at point: CGPoint, geometry: ShelfGeometry, width: Double, height: Double, position: Double? = nil
    ) -> Int? {
        geometry.record(
            atX: point.x - width / 2, y: point.y - height / 2,
            position: position ?? scroll.position(at: .now), count: albums.count,
            reach: geometry.reach(inWidth: width))
    }

    /// Return: plays the album in the middle from its first track (#96).
    private func playMiddle() {
        guard !albums.isEmpty, let onPlay else { return }
        onPlay(albums[ShelfScroll.index(of: scroll.position(at: .now), count: albums.count)])
    }

    /// Rolls one record per arrow key or wheel notch, on from where a roll under way is heading.
    private func roll(by step: Int) {
        let target = ShelfStep.target(
            from: scroll.position(at: .now), pending: scroll.motionEnd?.target, by: step, count: albums.count)
        jump(toAlbum: Int(target))
    }

    /// A scroll over the shelf: a trackpad drags and flings it, a mouse wheel steps a record a
    /// notch. Returns whether the shelf took the event.
    private func scrolled(_ event: ScrollWheelMonitor.Event, pointsPerRecord: Double) -> Bool {
        guard !albums.isEmpty else { return false }
        if event.isMomentum { return true }
        switch event.phase {
        case .began:
            wheel = ShelfWheel(from: scroll.position(at: .now))
            fallthrough
        case .changed:
            guard var current = wheel else { return true }
            let position = current.scroll(
                by: event.delta, at: event.time, pointsPerRecord: pointsPerRecord, count: albums.count)
            wheel = current
            scroll.mode = .dragging(start: current.start, current: position)
        case .ended:
            guard let current = wheel else { return true }
            roll(current.release(at: event.time, pointsPerRecord: pointsPerRecord, count: albums.count))
            wheel = nil
        case .none:
            if event.isPrecise {
                // A smooth-scrolling mouse: a record for every 40 pt of deltas.
                wheelNotches += event.delta
                guard abs(wheelNotches) >= 40 else { return true }
                roll(by: ShelfStep.notch(wheelNotches))
                wheelNotches = 0
            } else {
                let step = ShelfStep.notch(event.delta)
                if step != 0 { roll(by: step) }
            }
        }
        return true
    }
    #endif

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

    var isDragging: Bool {
        if case .dragging = mode { true } else { false }
    }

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

    #if os(macOS)
    /// The main area's side margins and the space above the header (frame `Mac · Shelf`: 28 pt,
    /// and the title 14 pt down).
    static let macMargin = 28.0
    static let macHeaderTop = 14.0
    #endif

    init(size: CGSize) {
        // The middle cover faces the viewer, a whole record wide: a window too narrow for it and
        // its first neighbours shrinks the shelf (#85).
        #if os(macOS)
        // The Mac keeps the frame's 232 pt; the grid under the shelf takes the rest of the
        // height (#104).
        kind = .portrait
        falloff = size.width > 1_000 ? ShelfGeometry.wideFalloff : ShelfGeometry.standardFalloff
        recordHeight = ShelfGeometry.recordHeight(preferred: 232, fittingWidth: size.width, falloff: falloff)
        // The frame's lens is 292 pt for 232, and its A–Z rail sits right under it.
        shelfHeight = 1.26 * recordHeight
        barHeight = 26
        #else
        let landscape = size.width > size.height
        kind = landscape ? .landscape : .portrait
        falloff = ShelfGeometry.standardFalloff
        recordHeight = ShelfGeometry.recordHeight(
            preferred: landscape ? 200 : 270, fittingWidth: size.width, falloff: falloff)
        // From the frames: 340 pt for 270, 250 pt for 200.
        shelfHeight = kind == .landscape ? 1.25 * recordHeight : 1.26 * recordHeight
        barHeight = kind == .landscape ? 0 : 52
        #endif
    }
}

/// The selected album under the portrait shelf: artist, title, then year, genre and tracks.
private struct PortraitCaption: View {
    let album: ShelfAlbum

    var body: some View {
        VStack(spacing: 2) {
            // The artist in grey, in the mono face in capitals like the header's kicker, so the
            // title under it carries the weight (#102).
            Text(album.artist.uppercased())
                .font(Typeface.mono(11, weight: .medium))
                .tracking(0.8)
                .foregroundStyle(Palette.ink2)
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
            Text(album.artist.uppercased())
                .font(Typeface.mono(9.5, weight: .medium))
                .tracking(0.8)
                .foregroundStyle(Palette.ink2)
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
    /// What marks the current thing (the dot under the middle record, the A–Z bar's letter, the
    /// middle album's card): the ink. The interface is grayscale and colour comes only from the
    /// covers; the owner turned down the design's blue (docs/design.md → Look, #102).
    static let accent = ink
    /// The seekprint's played bars: a dark grey, so the played part reads against the light grey
    /// rest without the weight of the ink (#102).
    static let played = Color(red: 0x3B / 255, green: 0x3F / 255, blue: 0x47 / 255)
    /// Wells such as the queue's track numbers (`$panel`).
    static let panel = Color(red: 0xE7 / 255, green: 0xE9 / 255, blue: 0xEC / 255)
    /// The top of the Mac's Now Playing, fading to white (frame `Mac · Shelf` → Inspector, #70):
    /// a neutral grey where the frame washes the accent out (#102).
    static let nowPlayingWash = Color(red: 0xE3 / 255, green: 0xE5 / 255, blue: 0xE8 / 255)
}

/// The design's faces (docs/design.md → Look): Fira Sans Extra Condensed 800 for display and
/// IBM Plex Mono for metadata, bundled in `Fonts/` and registered by `AppFonts` (#51).
///
/// `relativeTo` scales a face with Dynamic Type from its design size at the default setting;
/// `nil` keeps it at that size, for text whose box is fixed by the shelf's geometry (the A–Z bar,
/// the spine letters and years). If a face failed to register, the system's condensed heavy or
/// monospaced face stands in, as it did before the fonts were bundled.
enum Typeface {
    static func display(_ size: Double, relativeTo style: Font.TextStyle? = .largeTitle) -> Font {
        guard AppFonts.isAvailable(AppFonts.display) else {
            return .system(size: size, weight: .heavy).width(.condensed)
        }
        return custom(AppFonts.display, size: size, relativeTo: style)
    }

    /// Plex Mono comes in Regular and Medium only; heavier weights, such as the A–Z bar's current
    /// letter, take Medium, the heaviest bundled.
    static func mono(_ size: Double, weight: Font.Weight = .regular, relativeTo style: Font.TextStyle? = .caption2) -> Font {
        let face = weight == .regular || weight == .light || weight == .thin || weight == .ultraLight
            ? AppFonts.monoRegular : AppFonts.monoMedium
        guard AppFonts.isAvailable(face) else {
            return .system(size: size, weight: weight, design: .monospaced)
        }
        return custom(face, size: size, relativeTo: style)
    }

    private static func custom(_ face: AppFonts.Face, size: Double, relativeTo style: Font.TextStyle?) -> Font {
        if let style {
            .custom(face.postScriptName, size: size, relativeTo: style)
        } else {
            .custom(face.postScriptName, fixedSize: size)
        }
    }
}
