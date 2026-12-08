#if os(macOS)
import BSidesKit
import SwiftUI
import os

/// The grid under the Mac's shelf (frame `Mac · Shelf` → Mac Grid, #104): the current letter
/// large, the range of artists it shows, then cards of the albums around the one in the middle
/// of the shelf, as many as the area holds (`ShelfGrid` in BSidesKit). The middle album's card is
/// marked; a click on a card rolls the shelf to it, a double click plays it. The grid follows the
/// shelf as it rolls, a row at a time.
struct ShelfAlbumGrid: View {
    let albums: [ShelfAlbum]
    let covers: CoverStore
    /// The album in the middle of the shelf.
    let middle: Int
    /// The middle album's initial, for an A–Z shelf; the frame draws it large.
    let letter: String?
    let select: (Int) -> Void
    let play: ((ShelfAlbum) -> Void)?

    /// The head's height: the letter in the display face at 30 pt.
    private static let headHeight = 36.0
    /// From the rail to the head, and from the head to the cards (frame: 22 and 18 pt).
    private static let headTop = 18.0
    private static let headGap = 16.0

    var body: some View {
        GeometryReader { proxy in
            let room = proxy.size.height - Self.headTop - Self.headHeight - Self.headGap - 16
            let grid = ShelfGrid(width: proxy.size.width, height: room)
            let shown = grid.window(middle: middle, count: albums.count)
            VStack(alignment: .leading, spacing: 0) {
                head(shown)
                    .frame(height: Self.headHeight, alignment: .bottomLeading)
                    .padding(.top, Self.headTop)
                    .padding(.bottom, Self.headGap)
                VStack(alignment: .leading, spacing: ShelfGrid.rowGap) {
                    ForEach(0..<grid.rows, id: \.self) { row in
                        HStack(alignment: .top, spacing: grid.spacing) {
                            ForEach(rowIndices(row, grid: grid, shown: shown), id: \.self) { index in
                                card(index, width: grid.cardWidth)
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            #if DEBUG
            // The grid's size, for checking a run without a screenshot (#104): what's left under
            // the last row is less than a row.
            .onChange(of: "\(grid.columns)×\(grid.rows), cards \(Int(grid.cardWidth)) pt, showing \(shown), left under the cards \(Int(room - Double(grid.rows) * (grid.cardHeight + ShelfGrid.rowGap) + ShelfGrid.rowGap)) pt", initial: true) { _, summary in
                Logger(subsystem: "com.silachev.bsides", category: "mac").notice("Album grid: \(summary, privacy: .public)")
            }
            #endif
        }
    }

    private func rowIndices(_ row: Int, grid: ShelfGrid, shown: Range<Int>) -> [Int] {
        let start = shown.lowerBound + row * grid.columns
        let end = min(start + grid.columns, shown.upperBound)
        return start < end ? Array(start..<end) : []
    }

    /// "P" large in the display face, then "PORTISHEAD → SNEAKER PIMPS" in the mono face.
    private func head(_ shown: Range<Int>) -> some View {
        HStack(alignment: .lastTextBaseline, spacing: 10) {
            if let letter {
                Text(letter)
                    .font(Typeface.display(30, relativeTo: nil))
                    .tracking(-0.8)
                    .foregroundStyle(Palette.ink)
            }
            if let first = shown.first, let last = shown.last {
                Text(ShelfGrid.range(first: albums[first].artist, last: albums[last].artist))
                    .font(Typeface.mono(9.5, weight: .medium, relativeTo: nil))
                    .tracking(0.8)
                    .foregroundStyle(Palette.ink3)
                    .lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func card(_ index: Int, width: Double) -> some View {
        let album = albums[index]
        return MacAlbumCard(album: album, covers: covers, width: width, isSelected: index == middle)
            .onTapGesture(count: 2) { play?(album) }
            .onTapGesture { select(index) }
            .accessibilityHint("Selects the album on the shelf; a double click plays it")
            // Play and the album's download (#150).
            .contextMenu { AlbumContextMenu(album: album, play: play) }
            .accessibilityIdentifier("shelf.gridCard")
    }
}

/// An album's card (frame `Mac · Shelf` → Mac Card, #104): the cover, then the title and the
/// artist under it. The selected album's card is marked in ink: the interface is grayscale
/// (#102), where the frame draws it in blue. The grid under the shelf and the grid view (#108)
/// share it.
struct MacAlbumCard: View {
    let album: ShelfAlbum
    let covers: CoverStore
    let width: Double
    let isSelected: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            InspectorCover(album: album, covers: covers, size: width)
                .frame(width: width, height: width)
                .clipShape(.rect(cornerRadius: 5))
                .overlay {
                    RoundedRectangle(cornerRadius: 5)
                        .strokeBorder(isSelected ? Palette.ink : .black.opacity(0.08), lineWidth: isSelected ? 2 : 0.5)
                }
            VStack(alignment: .leading, spacing: 8) {
                Text(album.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                Text(album.artist)
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.ink2)
            }
            .lineLimit(1)
        }
        .frame(width: width, alignment: .leading)
        .dimmedWhenOffline(album.id)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
#endif
