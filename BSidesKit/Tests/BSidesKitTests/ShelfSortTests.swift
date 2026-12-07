import Foundation
import Testing
import BSidesDemo
@testable import BSidesKit

/// docs/design.md → The shelf → Colour sort (#14).
@Suite("Colour sort")
struct ColourSortTests {
    func album(_ id: String, _ hex: String?, artist: String = "Ashen Coast") -> Album {
        Album(
            id: id, title: "Album \(id)", artistName: artist,
            coverColors: hex.map { CoverColors(topLeft: $0, topRight: "000000", bottomRight: "000000", bottomLeft: "000000") })
    }

    @Test("The spine colour is the top-left of the cover colours")
    func spineColourIsTheTopLeft() {
        let colour = SpineColour.of(album("1", "1F45C2"))
        #expect(colour == SpineColour(red: 0x1F / 255, green: 0x45 / 255, blue: 0xC2 / 255))
        #expect(SpineColour.of(album("2", nil)) == nil)
        #expect(SpineColour(hex: "12345") == nil)
        #expect(SpineColour(hex: "zzzzzz") == nil)
    }

    @Test("Hue is measured in degrees from red")
    func hueInDegrees() {
        #expect(SpineColour(hex: "FF0000")?.hue == 0)
        #expect(SpineColour(hex: "FFFF00")?.hue == 60)
        #expect(SpineColour(hex: "00FF00")?.hue == 120)
        #expect(SpineColour(hex: "0000FF")?.hue == 240)
        #expect(SpineColour(hex: "FF00FF")?.hue == 300)
        #expect(abs((SpineColour(hex: "FF0080")?.hue ?? 0) - 329.9) < 0.1)
        #expect(SpineColour(hex: "808080")?.hue == 0)
    }

    @Test("The colour sort runs the hues from orange round to red, then greys, then no colour")
    func colourSortIsASpectrum() {
        let albums = [
            album("none", nil),
            album("black", "0E0F12"),
            album("red", "D01010"),
            album("blue", "1F45C2"),
            album("white", "FAFAFA"),
            album("crimson", "A51724"),
            album("orange", "EE8D13"),
            album("green", "3C9A40"),
            album("grey", "8F9098"),
            album("violet", "6A3A9D"),
            album("yellow", "E8D020"),
            album("cyan", "20B0C0"),
        ]
        let sorted = AlbumOrder.colour.sorted(albums).map(\.id)
        #expect(sorted == [
            "orange", "yellow", "green", "cyan", "blue", "violet", "crimson", "red",
            "white", "grey", "black", "none",
        ])
    }

    @Test("Reds either side of 0° stand together at the end of the hues")
    func redsStandTogether() {
        let justAbove = SpectrumPlace(SpineColour(hex: "D02010")!)  // about 5°
        let justBelow = SpectrumPlace(SpineColour(hex: "D01030")!)  // about 350°
        let orange = SpectrumPlace(SpineColour(hex: "EE8D13")!)
        let magenta = SpectrumPlace(SpineColour(hex: "C020C0")!)
        #expect(orange < magenta)
        #expect(magenta < justBelow)
        #expect(justBelow < justAbove)
    }

    @Test("A tinted near-black or a washed-out colour stands with the greys")
    func nearGreysAreGreys() {
        #expect(SpectrumPlace(SpineColour(hex: "191C22")!).isGrey)  // blue-black
        #expect(SpectrumPlace(SpineColour(hex: "200808")!).isGrey)  // red-black, dark
        #expect(SpectrumPlace(SpineColour(hex: "FCF9FA")!).isGrey)  // off-white
        #expect(!SpectrumPlace(SpineColour(hex: "012766")!).isGrey)  // navy is a colour
        #expect(!SpectrumPlace(SpineColour(hex: "4E512A")!).isGrey)  // olive is a colour
    }

    @Test("Spines of the same colour fall back to A–Z")
    func sameColourGoesAToZ() {
        let albums = [album("z", "1F45C2", artist: "Zinc Lanterns"), album("a", "1F45C2", artist: "The Ashen Coast")]
        #expect(AlbumOrder.colour.sorted(albums).map(\.id) == ["a", "z"])
    }

    @Test("The saved sort keeps its name, so a sort chosen before an update still loads")
    func savedSortNamesAreFixed() {
        #expect(AlbumOrder.allCases.map(\.rawValue) == ["artist", "year", "dateAdded", "plays", "colour"])
    }
}

/// docs/design.md → The shelf → The A–Z index (#14).
@Suite("A–Z index")
struct ShelfIndexTests {
    @Test("Initials follow the A–Z key: The is ignored, accents folded, the rest under #")
    func initialsFollowTheSortKey() {
        #expect(ShelfIndex.initial(of: "The Paper Moths") == "P")
        #expect(ShelfIndex.initial(of: "Theory Club") == "T")
        #expect(ShelfIndex.initial(of: "émile okra") == "E")
        #expect(ShelfIndex.initial(of: "808 Static") == "#")
        #expect(ShelfIndex.initial(of: "!Hush") == "#")
        #expect(ShelfIndex.initial(of: "Яблоко") == "#")
        #expect(ShelfIndex.initial(of: nil) == "#")
        #expect(ShelfIndex.initial(of: "  ") == "#")
    }

    @Test("Initials use the cached artist's sort name, as the A–Z sort does")
    func initialsUseTheArtistSortName() {
        let artists = ["b": Artist(id: "b", title: "The Bellows", titleSort: "Bellows")]
        let albums = [Album(id: "1", title: "One", artistID: "b", artistName: "The Bellows")]
        #expect(ShelfIndex(albums: albums, artists: artists).initials == ["B"])
    }

    @Test("The bar runs A to Z, then #")
    func barLetters() {
        #expect(ShelfIndex.letters.count == 27)
        #expect(ShelfIndex.letters.first == "A")
        #expect(ShelfIndex.letters.dropLast().last == "Z")
        #expect(ShelfIndex.letters.last == "#")
    }

    @Test("A letter jumps to the first album of its initial")
    func letterJumpsToFirstAlbum() {
        let index = ShelfIndex(initials: ["#", "A", "A", "C", "C", "C", "P", "W"])
        #expect(index.target(for: "A") == 1)
        #expect(index.target(for: "C") == 3)
        #expect(index.target(for: "P") == 6)
        #expect(index.target(for: "#") == 0)
    }

    @Test("A letter with no albums jumps to the next letter that has some, or the last before it")
    func emptyLetterJumpsOn() {
        let index = ShelfIndex(initials: ["A", "C", "C", "P", "W"])
        #expect(index.target(for: "B") == 1)
        #expect(index.target(for: "D") == 3)
        #expect(index.target(for: "X") == 4)
        #expect(index.target(for: "#") == 4)
        #expect(!index.contains("B"))
        #expect(index.contains("C"))
        #expect(ShelfIndex(initials: []).target(for: "A") == nil)
    }

    @Test("The letters under the spines mark where each initial starts")
    func marksWhereEachInitialStarts() {
        let index = ShelfIndex(initials: ["A", "A", "C", "C", "C", "P", "W", "W"])
        #expect(index.marks.map(\.letter) == ["A", "C", "P", "W"])
        #expect(index.marks.map(\.index) == [0, 2, 5, 6])
        #expect(index.marks(in: 1..<6).map(\.index) == [2, 5])
        #expect(index.marks(in: 7..<8).isEmpty)
        #expect(index.marks(in: 0..<0).isEmpty)
    }

    @Test("The bar highlights the initial of the album in the middle")
    func highlightsTheMiddleAlbumsInitial() {
        let index = ShelfIndex(initials: ["A", "C"])
        #expect(index.letter(at: 1) == "C")
        #expect(index.letter(at: 2) == nil)
        #expect(index.letter(at: -1) == nil)
    }

    @Test("On the demo shelf sorted A–Z each initial stands in one run")
    func demoShelfRunsOncePerInitial() {
        let albums = AlbumOrder.artist.sorted(DemoPlexLibrary().allAlbums.map(Album.init))
        let index = ShelfIndex(albums: albums)
        #expect(index.initials.count == 120)
        #expect(Set(index.marks.map(\.letter)).count == index.marks.count)
        // "The Paper Comets" files under P, not T.
        let paper = albums.firstIndex { $0.artistName == "The Paper Comets" }
        #expect(paper.map { index.initials[$0] } == "P")
        let letters = index.marks.map(\.letter)
        #expect(letters == letters.sorted())
    }
}

/// docs/design.md → The shelf → The A–Z index: the jump rolls the shelf (#14).
@Suite("Shelf jump")
struct ShelfJumpTests {
    @Test("A jump rolls from where the shelf is and lands exactly on the target")
    func rollsAndLands() {
        let jump = ShelfJump(from: 3.4, to: 40)
        #expect(jump.position(at: 0) == 3.4)
        #expect(jump.position(at: jump.duration) == 40)
        #expect(jump.position(at: jump.duration + 1) == 40)
        var last = jump.position(at: 0)
        for step in 1...50 {
            let next = jump.position(at: jump.duration * Double(step) / 50)
            #expect(next >= last)
            last = next
        }
    }

    @Test("A far jump takes longer than a near one, but never more than 0.7 s")
    func durationGrowsAndIsCapped() {
        let near = ShelfJump(from: 0, to: 1).duration
        let mid = ShelfJump(from: 0, to: 10).duration
        let far = ShelfJump(from: 5_000, to: 0).duration
        #expect(near >= 0.3)
        #expect(mid > near)
        #expect(far <= 0.7)
        #expect(far >= mid)
        #expect(ShelfJump(from: 4, to: 4).duration == 0)
    }
}
