import Foundation
import Testing
@testable import BSidesKit

/// The Mac's grid and list views and the view switch (#108).
@Suite("Shelf views")
struct ShelfViewsTests {
    static func album(
        _ id: String, _ title: String, artist: String?, year: Int? = nil, genre: String? = nil,
        tracks: Int? = nil, added: Int? = nil, plays: Int = 0
    ) -> Album {
        Album(
            id: id, title: title, artistName: artist, year: year, trackCount: tracks, playCount: plays,
            addedAt: added.map { Date(timeIntervalSince1970: TimeInterval($0)) },
            genres: genre.map { [$0] } ?? [])
    }

    /// In the shelf's A–Z order.
    static let rows = [
        album("1", "Low Tide", artist: "Aurora Vale", year: 1997, genre: "Ambient", tracks: 9, added: 300, plays: 4),
        album("2", "Glass Harbour", artist: "Aurora Vale", year: 2003, genre: "Trip hop", tracks: 11, added: 100, plays: 12),
        album("3", "after hours", artist: "Brine Choir", year: nil, genre: nil, tracks: 7, added: 200, plays: 0),
        album("4", "Émeute", artist: "The Copper Lanterns", year: 1997, genre: "ambient", tracks: 12, added: nil, plays: 4),
    ].map(AlbumRow.init)

    private func ids(_ rows: [AlbumRow]) -> [String] { rows.map(\.id) }

    @Test("The saved view keeps its name, and an unknown one reads as the shelf")
    func savedViewKeepsItsName() {
        #expect(ShelfViewMode.allCases.map(\.rawValue) == ["shelf", "grid", "list"])
        #expect(ShelfViewMode.defaultsKey == "ShelfView")
        #expect(ShelfViewMode(rawValue: "carousel") == nil)
    }

    @Test("The list sorts by a column, ties keep the shelf's order, and empty values go last")
    func listSortsByColumn() {
        #expect(ids(AlbumListSort(column: .title, ascending: true).sorted(Self.rows)) == ["3", "4", "2", "1"])
        #expect(ids(AlbumListSort(column: .title, ascending: false).sorted(Self.rows)) == ["1", "2", "4", "3"])
        // 1997 twice: the shelf's order breaks the tie; no year last, either way.
        #expect(ids(AlbumListSort(column: .year, ascending: true).sorted(Self.rows)) == ["1", "4", "2", "3"])
        #expect(ids(AlbumListSort(column: .year, ascending: false).sorted(Self.rows)) == ["2", "1", "4", "3"])
        // Genres fold case: "Ambient" and "ambient" tie.
        #expect(ids(AlbumListSort(column: .genre, ascending: true).sorted(Self.rows)) == ["1", "4", "2", "3"])
        #expect(ids(AlbumListSort(column: .added, ascending: false).sorted(Self.rows)) == ["1", "3", "2", "4"])
        #expect(ids(AlbumListSort(column: .plays, ascending: false).sorted(Self.rows)) == ["2", "1", "4", "3"])
        #expect(ids(AlbumListSort(column: .tracks, ascending: true).sorted(Self.rows)) == ["3", "1", "2", "4"])
        // Artists sort as the shelf does, without a leading "The".
        #expect(ids(AlbumListSort(column: .artist, ascending: false).sorted(Self.rows)) == ["4", "3", "1", "2"])
    }

    @Test("A column's first click sorts names A to Z, but the date added and plays newest and most first")
    func firstClickDirection() {
        #expect(AlbumColumn.allCases.filter { !$0.firstAscending } == [.added, .plays])
    }

    @Test("The list's order is saved by name and an unknown one reads as the shelf's order")
    func savedListSort() {
        let sort = AlbumListSort(column: .plays, ascending: false)
        #expect(sort.savedValue == "plays.descending")
        #expect(AlbumListSort(savedValue: "plays.descending") == sort)
        #expect(AlbumListSort(savedValue: "") == nil)
        #expect(AlbumListSort(savedValue: "colour.ascending") == nil)
        #expect(AlbumListSort(savedValue: "title.sideways") == nil)
    }

    @Test("The grid's cards stay near the frame's 146 pt and fill the width")
    func gridLayoutFillsTheWidth() {
        for width in [300.0, 520, 796, 1_000, 1_400, 2_400] {
            let layout = AlbumGridLayout(width: width)
            let used = Double(layout.columns) * layout.cardWidth + Double(layout.columns - 1) * layout.spacing
            #expect(abs(used - width) < 1e-9, "width \(width)")
            #expect(layout.cardWidth >= ShelfGrid.smallestCard && layout.cardWidth <= ShelfGrid.largestCard, "width \(width)")
        }
        #expect(AlbumGridLayout(width: 796).columns == 5)
    }

    @Test("An A–Z grid has a section per initial; other orders have one without a head")
    func gridSections() {
        let index = ShelfIndex(initials: ["#", "A", "A", "B", "D", "D", "D", "#"])
        let sections = AlbumGridSection.sections(count: 8, index: index)
        #expect(sections.map(\.letter) == ["#", "A", "B", "D", "#"])
        #expect(sections.map(\.range) == [0..<1, 1..<3, 3..<4, 4..<7, 7..<8])
        // Two runs of # stay apart.
        #expect(Set(sections.map(\.id)).count == sections.count)
        #expect(AlbumGridSection.sections(count: 8, index: nil) == [AlbumGridSection(letter: nil, range: 0..<8)])
        #expect(AlbumGridSection.sections(count: 0, index: nil).isEmpty)
        #expect(AlbumGridSection.section(of: 5, in: sections)?.letter == "D")
        #expect(AlbumGridSection.section(of: 7, in: sections)?.id == 7)
        #expect(AlbumGridSection.section(of: 8, in: sections) == nil)
    }

    @Test("A section breaks into rows, the last one short")
    func sectionRows() {
        let section = AlbumGridSection(letter: "D", range: 4..<11)
        #expect(section.rows(columns: 3) == [4..<7, 7..<10, 10..<11])
        #expect(section.rowStart(of: 8, columns: 3) == 7)
        #expect(section.rowStart(of: 10, columns: 3) == 10)
    }

    @Test("The arrows move the grid's selection a card or a row, through the sections")
    func gridArrows() {
        // Columns of 3: section A holds 0–3 (rows 0–2, 3), section B 4–8 (rows 4–6, 7–8).
        let layout = AlbumGridLayout(width: 3 * 146 + 2 * 16)
        #expect(layout.columns == 3)
        let sections = [AlbumGridSection(letter: "A", range: 0..<4), AlbumGridSection(letter: "B", range: 4..<9)]
        #expect(layout.step(from: 3, .right, sections: sections) == 4)
        #expect(layout.step(from: 0, .left, sections: sections) == 0)
        #expect(layout.step(from: 8, .right, sections: sections) == 8)
        #expect(layout.step(from: 1, .down, sections: sections) == 3)  // the short row's only card
        #expect(layout.step(from: 3, .down, sections: sections) == 4)  // into section B
        #expect(layout.step(from: 6, .down, sections: sections) == 8)  // the short row's last card
        #expect(layout.step(from: 5, .up, sections: sections) == 3)
        #expect(layout.step(from: 1, .up, sections: sections) == 1)  // the first row
        #expect(layout.step(from: 8, .down, sections: sections) == 8)  // the last row
    }

    @Test("10,000 albums become rows, sections and a sorted list quickly")
    func tenThousandAlbums() {
        let albums = (0..<10_000).map { index in
            Self.album(
                "al\(index)", "Invented Album \(index)", artist: "Made-up Artist \(index % 1_500)",
                year: index % 7 == 0 ? nil : 1960 + index % 60, genre: "Genre \(index % 40)",
                tracks: index % 20, added: index, plays: index % 13)
        }
        let clock = ContinuousClock()
        var sorted: [[AlbumRow]] = []
        var sections: [AlbumGridSection] = []
        let elapsed = clock.measure {
            let shelf = AlbumOrder.artist.sorted(albums)
            let rows = shelf.map(AlbumRow.init)
            sections = AlbumGridSection.sections(count: shelf.count, index: ShelfIndex(albums: shelf))
            for column in AlbumColumn.allCases {
                sorted.append(AlbumListSort(column: column, ascending: true).sorted(rows))
            }
        }
        #expect(sorted.allSatisfy { $0.count == 10_000 })
        #expect(sections.reduce(0) { $0 + $1.range.count } == 10_000)
        // About 0.25 s in a debug build on an M-series Mac; the margin is for CI's shared runners.
        #expect(elapsed < .seconds(4), "took \(elapsed)")
        print("10,000 albums as rows, sections and seven sorts: \(elapsed)")
    }
}
