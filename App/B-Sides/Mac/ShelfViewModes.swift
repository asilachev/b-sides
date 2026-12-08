#if os(macOS)
import BSidesKit
import SwiftUI
import os

/// The view switch beside the sort chips (frame `Mac · Shelf` → Mac Views, #108): a white well
/// with a hairline, like the chips, and an icon per view, the chosen one on a grey well in ink,
/// the others in a quieter grey. ⌘1, ⌘2 and ⌘3 in the View menu do the same.
struct ShelfMacViewSwitch: View {
    @Binding var mode: ShelfViewMode

    var body: some View {
        HStack(spacing: 2) {
            ForEach(ShelfViewMode.allCases, id: \.self) { choice in
                let selected = choice == mode
                Button {
                    mode = choice
                } label: {
                    Image(systemName: choice.systemImage)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(selected ? Palette.ink : Palette.ink3)
                        .frame(width: 28, height: 24)
                        .background(selected ? Palette.panel : .clear, in: .rect(cornerRadius: 6))
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help("\(choice.name) (\(choice.command.shortcut.description))")
                .accessibilityLabel(choice.name)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(3)
        .background(.white, in: .rect(cornerRadius: 9))
        .overlay {
            RoundedRectangle(cornerRadius: 9)
                .strokeBorder(Color(red: 0xE1 / 255, green: 0xE3 / 255, blue: 0xE7 / 255), lineWidth: 1)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("View")
    }
}

extension ShelfViewMode {
    /// The frame draws Lucide's gallery-horizontal, layout-grid and list; these are the system's
    /// nearest symbols.
    var systemImage: String {
        switch self {
        case .shelf: "rectangle.split.3x1"
        case .grid: "square.grid.2x2"
        case .list: "list.bullet"
        }
    }

    /// The View menu's command for the view, for its shortcut.
    var command: MacCommand {
        switch self {
        case .shelf: .viewShelf
        case .grid: .viewGrid
        case .list: .viewList
        }
    }
}

/// The grid view (#108): every album as a card of the frame's style (`MacAlbumCard`), in the
/// shelf's order, under a head per initial on an A–Z shelf that stays pinned while its albums
/// scroll by. Only the rows on screen are built, so 10,000 albums scroll as smoothly as 100.
///
/// The selected album is the shelf's middle one, shared with the inspector: a click selects, a
/// double click or Return plays; ← and → (from the Controls menu) step a card, ↑ and ↓ a row.
struct MacAlbumGridView: View {
    let albums: [ShelfAlbum]
    let covers: CoverStore
    /// The A–Z index, for an A–Z shelf: a section per initial.
    let index: ShelfIndex?
    let selected: Int
    let select: (Int) -> Void
    let play: ((ShelfAlbum) -> Void)?
    let focus: FocusState<Bool>.Binding

    /// From the head to the cards, and between the sections.
    private static let headHeight = 44.0

    var body: some View {
        GeometryReader { proxy in
            let layout = AlbumGridLayout(width: max(proxy.size.width - 2 * ShelfLayout.macMargin, 1))
            let sections = AlbumGridSection.sections(count: albums.count, index: index)
            ScrollViewReader { scroller in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: ShelfGrid.rowGap, pinnedViews: .sectionHeaders) {
                        ForEach(sections) { section in
                            Section {
                                ForEach(section.rows(columns: layout.columns), id: \.lowerBound) { row in
                                    HStack(alignment: .top, spacing: layout.spacing) {
                                        ForEach(row, id: \.self) { index in
                                            card(index, width: layout.cardWidth)
                                        }
                                    }
                                    .frame(height: layout.cardHeight, alignment: .top)
                                    .id(row.lowerBound)
                                }
                            } header: {
                                if let letter = section.letter {
                                    head(letter, count: section.range.count)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, ShelfLayout.macMargin)
                    .padding(.top, 8)
                    .padding(.bottom, 28)
                }
                .scrollContentBackground(.hidden)
                .focusable()
                .focused(focus)
                .focusEffectDisabled()
                .onKeyPress(.upArrow) { step(.up, layout: layout, sections: sections) }
                .onKeyPress(.downArrow) { step(.down, layout: layout, sections: sections) }
                .onAppear {
                    focus.wrappedValue = true
                    reveal(selected, layout: layout, sections: sections, scroller: scroller, anchor: .center)
                }
                .onChange(of: selected) { _, selected in
                    reveal(selected, layout: layout, sections: sections, scroller: scroller, anchor: nil)
                }
                #if DEBUG
                // The grid's layout, for checking a run without a screenshot (#108).
                .onChange(of: "\(layout.columns) columns of \(Int(layout.cardWidth)) pt, \(sections.count) sections (\(sections.compactMap(\.letter).joined())), selected \(selected)", initial: true) { _, summary in
                    Logger(subsystem: "com.silachev.bsides", category: "mac").notice("Grid view: \(summary, privacy: .public)")
                }
                #endif
            }
        }
    }

    /// Scrolls the selected album's row into view: to the middle when the grid opens, just enough
    /// when the selection moves.
    private func reveal(
        _ index: Int, layout: AlbumGridLayout, sections: [AlbumGridSection], scroller: ScrollViewProxy,
        anchor: UnitPoint?
    ) {
        guard let section = AlbumGridSection.section(of: index, in: sections) else { return }
        scroller.scrollTo(section.rowStart(of: index, columns: layout.columns), anchor: anchor)
    }

    private func step(_ direction: AlbumGridLayout.Direction, layout: AlbumGridLayout, sections: [AlbumGridSection]) -> KeyPress.Result {
        select(layout.step(from: selected, direction, sections: sections))
        return .handled
    }

    /// "P" large in the display face, then "12 ALBUMS", on the page's colour while pinned.
    private func head(_ letter: String, count: Int) -> some View {
        HStack(alignment: .lastTextBaseline, spacing: 10) {
            Text(letter)
                .font(Typeface.display(30, relativeTo: nil))
                .tracking(-0.8)
                .foregroundStyle(Palette.ink)
            Text(count == 1 ? "1 ALBUM" : "\(count.formatted()) ALBUMS")
                .font(Typeface.mono(9.5, weight: .medium, relativeTo: nil))
                .tracking(0.8)
                .foregroundStyle(Palette.ink3)
            Spacer(minLength: 0)
        }
        .frame(height: Self.headHeight, alignment: .bottomLeading)
        .padding(.bottom, 6)
        .background(Palette.background)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private func card(_ index: Int, width: Double) -> some View {
        let album = albums[index]
        return MacAlbumCard(album: album, covers: covers, width: width, isSelected: index == selected)
            .onTapGesture(count: 2) { play?(album) }
            .onTapGesture {
                focus.wrappedValue = true
                select(index)
            }
            .accessibilityHint("Selects the album; a double click plays it")
            // Play and the album's download (#150).
            .contextMenu { AlbumContextMenu(album: album, play: play) }
    }
}

/// The list view (#108): a row per album with its title, artist, year, genre, tracks, date added
/// and plays, in the shelf's order until a click on a column's head sorts by it. The Mac's own
/// table, so only the rows on screen are drawn and the arrows, Return and Full Keyboard Access
/// work as everywhere else on the Mac. A double click or Return plays the album.
struct MacAlbumList: View {
    /// In the shelf's order.
    let rows: [AlbumRow]
    let selectedID: String?
    let select: (String) -> Void
    let play: (String) -> Void
    /// The album of a row, for its download in the row's menu (#150).
    let album: (String) -> ShelfAlbum?
    /// The column the list is sorted by; `nil` for the shelf's order.
    @Binding var sort: AlbumListSort?

    @Environment(\.playback) private var playback

    /// The rows in the column's order, kept with the shelf's arrangement: the table gets its rows
    /// on its first frame, and the same array until they or the sort change (#149).
    private var sorted: [AlbumRow] { ShelfCache.shared.rows(rows, sortedBy: sort) }

    var body: some View {
        MacAlbumTable(
            rows: sorted, selectedID: selectedID, availability: playback?.offline.availability,
            playback: playback, select: select, play: play, album: album, sort: $sort
        )
        .onAppear { logOrder() }
        .onChange(of: rows) { logOrder() }
        .onChange(of: sort) { logOrder() }
        .padding(.horizontal, ShelfLayout.macMargin - 8)
    }

    private func logOrder() {
        #if DEBUG
        // The list's order, for checking a run without a screenshot (#108).
        Logger(subsystem: "com.silachev.bsides", category: "mac").notice(
            "List view: \(sorted.count) rows by \(sort?.savedValue ?? "the shelf's order", privacy: .public), first \(sorted.prefix(3).map(\.id).joined(separator: ","), privacy: .public)")
        #endif
    }
}
#endif
