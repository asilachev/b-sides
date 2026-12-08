import Testing
@testable import BSidesKit

/// The album grid under the Mac's shelf (frame `Mac · Shelf` → Mac Grid, #104).
@Suite("Shelf grid")
struct ShelfGridTests {
    @Test("The frame's main area holds five cards of 146 pt across")
    func framesColumns() {
        // The frame: 796 pt between the margins, five 146 pt cards 16 pt apart (and a little
        // over, which the cards share).
        let grid = ShelfGrid(width: 796, height: 476)
        #expect(grid.columns == 5)
        #expect(grid.cardWidth >= 146 && grid.cardWidth < 150)
        #expect(grid.rows == 2)
    }

    @Test("The cards fill the width exactly")
    func cardsFillTheWidth() {
        for width in [300.0, 520, 796, 1_000, 1_400] {
            let grid = ShelfGrid(width: width, height: 1_000)
            let used = Double(grid.columns) * grid.cardWidth + Double(grid.columns - 1) * grid.spacing
            #expect(abs(used - width) < 1e-9, "width \(width)")
            #expect(grid.spacing == ShelfGrid.columnGap || grid.columns == 1, "width \(width)")
            #expect(grid.cardWidth >= ShelfGrid.smallestCard && grid.cardWidth <= ShelfGrid.largestCard || grid.columns == 1, "width \(width)")
        }
    }

    @Test("The grid picks its card size to fill the height, not only the width")
    func cardSizeFillsTheHeight() {
        for (width, height) in [(1_004.0, 560.0), (1_204, 560), (796, 600), (796, 900), (1_400, 700)] {
            let grid = ShelfGrid(width: width, height: height)
            let unused = height - Double(grid.rows) * (grid.cardHeight + ShelfGrid.rowGap) + ShelfGrid.rowGap
            #expect(grid.rows > 0)
            #expect(unused >= 0, "\(width)×\(height)")
            #expect(unused < 0.5 * (grid.cardHeight + ShelfGrid.rowGap), "\(width)×\(height): \(unused) left")
        }
    }

    @Test("A short window shows one row of smaller cards rather than none")
    func shortWindowShrinksTheCards() {
        let grid = ShelfGrid(width: 796, height: 150)
        #expect(grid.rows == 1)
        #expect(grid.cardHeight <= 150 + 1e-9)
        #expect(grid.columns > 5)
        #expect(grid.spacing >= ShelfGrid.columnGap)
        let used = Double(grid.columns) * grid.cardWidth + Double(grid.columns - 1) * grid.spacing
        #expect(abs(used - 796) < 1e-9)
        // Too short even for the smallest cover: no cards.
        #expect(ShelfGrid(width: 796, height: 100).rows == 0)
    }

    @Test("The Mac window at its smallest still shows a row of the grid (#201)")
    func smallestWindowShowsARow() {
        let grid = MacWindowSize.smallestGrid
        #expect(grid.rows >= 1)
        #expect(grid.capacity >= 2)
        // The 900 × 600 window allowed before left no room for a card.
        let before = ShelfGrid(width: 416 - 2 * MacWindowSize.margin, height: 600 - MacWindowSize.shelfChromeHeight)
        #expect(before.rows == 0)
    }

    @Test("The Mac's header keeps the chips beside the title when there's room, else under it (#201)")
    func headerStacksWhenNarrow() {
        // The window as it opens, 1,360 pt: the main area is about 847 pt.
        #expect(!MacWindowSize.headerStacks(mainAreaWidth: 847))
        // At the window's smallest the chips go under the title, and fit there.
        #expect(MacWindowSize.headerStacks(mainAreaWidth: MacWindowSize.narrowestMainArea))
        #expect(MacWindowSize.narrowestMainArea - 2 * MacWindowSize.margin >= MacWindowSize.sortControlWidth)
        // With the sidebar and the inspector, the smallest window fits CI's 1,024 pt screen.
        #expect(MacWindowSize.minWidth <= 1_024)
    }

    @Test("A taller window shows more rows, so nothing below the shelf stays empty")
    func rowsGrowWithTheHeight() {
        let short = ShelfGrid(width: 796, height: 200)
        let tall = ShelfGrid(width: 796, height: 800)
        #expect(short.rows == 1)
        #expect(tall.rows == 3)
        // What's left over is less than one more row.
        let left = 800 - (Double(tall.rows) * tall.cardHeight + Double(tall.rows - 1) * ShelfGrid.rowGap)
        #expect(left < tall.cardHeight + ShelfGrid.rowGap)
        #expect(ShelfGrid(width: 796, height: 100).rows == 0)
    }

    @Test("The middle album is in the first row, and the grid moves a row at a time")
    func middleInTheFirstRow() {
        let grid = ShelfGrid(width: 796, height: 476)  // 5 × 2
        #expect(grid.window(middle: 0, count: 100) == 0..<10)
        #expect(grid.window(middle: 4, count: 100) == 0..<10)
        #expect(grid.window(middle: 5, count: 100) == 5..<15)
        #expect(grid.window(middle: 37, count: 100) == 35..<45)
    }

    @Test("Near the end the grid shows the last cards that fill it")
    func lastCardsFillTheGrid() {
        let grid = ShelfGrid(width: 796, height: 476)
        #expect(grid.window(middle: 98, count: 100) == 90..<100)
        #expect(grid.window(middle: 99, count: 100).contains(99))
        // A shelf smaller than the grid shows all of it.
        #expect(grid.window(middle: 3, count: 7) == 0..<7)
        #expect(grid.window(middle: 0, count: 0).isEmpty)
        #expect(ShelfGrid(width: 796, height: 50).window(middle: 3, count: 7).isEmpty)
    }

    @Test("The range names the first and last artists in capitals")
    func rangeText() {
        #expect(ShelfGrid.range(first: "The Paper Moths", last: "Velvet Static") == "THE PAPER MOTHS → VELVET STATIC")
        #expect(ShelfGrid.range(first: "Amber Owls", last: "Amber Owls") == "AMBER OWLS")
    }
}
