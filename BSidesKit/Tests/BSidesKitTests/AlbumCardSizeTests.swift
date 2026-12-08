import Foundation
import Testing

@testable import BSidesKit

/// How large the Mac's album card is for the main area it opens over (#151, #201).
@Suite("Album card size")
struct AlbumCardSizeTests {
    @Test("In a roomy main area the card is 520 pt tall, its cover filling it and its column widest")
    func roomy() {
        let size = AlbumCardSize(room: CGSize(width: 1_200, height: 900))
        #expect(size.height == 520)
        #expect(size.cover == 520 - 2 * AlbumCardSize.padding)
        #expect(size.width == 2 * AlbumCardSize.padding + size.cover + AlbumCardSize.gap + AlbumCardSize.column.max)
    }

    @Test("At the window's smallest the card and its close button stay inside the main area (#201)")
    func fitsTheNarrowestMainArea() {
        let room = CGSize(width: MacWindowSize.narrowestMainArea, height: MacWindowSize.minHeight)
        let size = AlbumCardSize(room: room)
        #expect(size.width <= room.width)
        #expect(size.height <= room.height)
        #expect(size.cover >= AlbumCardSize.smallest.cover)
    }

    @Test("Any main area from the narrowest up fits the card")
    func fitsEveryWidth() {
        for width in stride(from: MacWindowSize.narrowestMainArea, through: 1_600, by: 20) {
            let size = AlbumCardSize(room: CGSize(width: width, height: 700))
            #expect(size.width <= width, "The card is \(size.width) pt wide in \(width) pt")
        }
    }
}
