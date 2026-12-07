import Foundation

/// The A–Z index of a shelf sorted A–Z (docs/design.md → The shelf → The A–Z index, #14): the
/// initial every album files under, where each initial starts, and where a letter jumps to.
///
/// Initials follow the A–Z sort's own key, so they always agree with the order: a leading "The"
/// is ignored ("The Paper Moths" files under P), accents are folded ("Émile" under E), and a name
/// that doesn't start with a letter from A to Z, such as a digit, a symbol or another script,
/// files under `#`.
public struct ShelfIndex: Equatable, Sendable {
    /// The letters of the A–Z bar, in the bar's order: A to Z, then `#`.
    public static let letters: [String] = (UInt8(ascii: "A")...UInt8(ascii: "Z"))
        .map { String(UnicodeScalar($0)) } + ["#"]

    /// Where an initial starts: the index of the first album of a run of albums under it.
    public struct Mark: Equatable, Sendable {
        public let letter: String
        public let index: Int
    }

    /// Each album's initial, in shelf order.
    public let initials: [String]
    /// Where each run of an initial starts, in shelf order: the letters under the spines.
    public let marks: [Mark]
    /// The first album under each letter.
    private let firsts: [String: Int]

    /// The index of albums sorted A–Z by `AlbumOrder.artist`.
    public init(albums: [Album], artists: [String: Artist] = [:]) {
        self.init(initials: albums.map { Self.initial(of: AlbumOrder.artistName(of: $0, artists: artists)) })
    }

    public init(initials: [String]) {
        self.initials = initials
        var marks: [Mark] = []
        var firsts: [String: Int] = [:]
        for (index, letter) in initials.enumerated() {
            if marks.last?.letter != letter { marks.append(Mark(letter: letter, index: index)) }
            if firsts[letter] == nil { firsts[letter] = index }
        }
        self.marks = marks
        self.firsts = firsts
    }

    /// The initial a name files under: its first letter as A–Z sorts it, or `#`. An album with no
    /// artist files under `#`.
    public static func initial(of name: String?) -> String {
        guard let first = AlbumOrder.sortKey(name)?.unicodeScalars.first,
            ("A"..."Z").contains(first) || ("a"..."z").contains(first)
        else { return "#" }
        return String(first).uppercased()
    }

    /// Whether any album files under `letter`.
    public func contains(_ letter: String) -> Bool { firsts[letter] != nil }

    /// Where tapping `letter` on the A–Z bar jumps: its first album. A letter no album files
    /// under jumps to the next letter that has some, in the bar's order, or else to the last
    /// letter before it that has some; `nil` only for an empty shelf.
    public func target(for letter: String) -> Int? {
        if let first = firsts[letter] { return first }
        guard let position = Self.letters.firstIndex(of: letter) else { return nil }
        let later = Self.letters[(position + 1)...].lazy.compactMap { firsts[$0] }.first
        let earlier = Self.letters[..<position].reversed().lazy.compactMap { firsts[$0] }.first
        return later ?? earlier
    }

    /// The initial of the album at `index`, the letter the bar highlights; `nil` outside the shelf.
    public func letter(at index: Int) -> String? {
        initials.indices.contains(index) ? initials[index] : nil
    }

    /// The marks that show among the records at `indices`, for the letters under the spines.
    public func marks(in indices: Range<Int>) -> [Mark] {
        // Marks are in shelf order, so the first one inside is found by bisection.
        var low = 0
        var high = marks.count
        while low < high {
            let middle = (low + high) / 2
            if marks[middle].index < indices.lowerBound { low = middle + 1 } else { high = middle }
        }
        return Array(marks[low...].prefix { $0.index < indices.upperBound })
    }
}
