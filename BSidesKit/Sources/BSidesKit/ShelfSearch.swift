import Foundation

/// Typing in the Mac's search field rolls the shelf to the album that best matches (#22). The
/// full search, with artists, tracks and results of its own, is #21; this only finds a record.
///
/// Matching ignores case and accents. An artist that starts with the query beats an album title
/// that does, which beats a word inside either that does, which beats the query anywhere; within
/// a rank the first album in the shelf's order wins, so the shelf lands where the reader expects.
public enum ShelfSearch {
    /// The index of the best match among `albums`, or `nil` when none matches or the query is
    /// blank.
    public static func bestMatch(_ query: String, in albums: [(artist: String, title: String)]) -> Int? {
        Index(albums).bestMatch(query)
    }

    /// The shelf's albums folded once, so each key typed searches without folding 10,000 names
    /// again (#149). `ShelfArrangement` builds one per shelf.
    public struct Index: Sendable {
        struct Entry: Sendable {
            let artist: String
            let title: String
            /// The words of the artist and the title, for a word that starts with the query.
            let words: [Substring]
        }

        let entries: [Entry]

        public init(_ albums: [(artist: String, title: String)]) {
            entries = albums.map { album in
                let artist = fold(album.artist)
                let title = fold(album.title)
                let words = (artist + " " + title).split(whereSeparator: { !$0.isLetter && !$0.isNumber })
                return Entry(artist: artist, title: title, words: words)
            }
        }

        public var count: Int { entries.count }

        /// The index of the best match, or `nil` when none matches or the query is blank.
        public func bestMatch(_ query: String) -> Int? {
            let needle = fold(query).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !needle.isEmpty else { return nil }
            var best: (index: Int, rank: Int)?
            for (index, entry) in entries.enumerated() {
                guard let rank = rank(of: needle, entry) else { continue }
                if best.map({ rank < $0.rank }) ?? true {
                    best = (index, rank)
                    if rank == 0 { break }
                }
            }
            return best?.index
        }

        /// 0 for an artist prefix, 1 a title prefix, 2 a word prefix in either, 3 anywhere.
        private func rank(of needle: String, _ entry: Entry) -> Int? {
            if entry.artist.hasPrefix(needle) { return 0 }
            if entry.title.hasPrefix(needle) { return 1 }
            if entry.words.contains(where: { $0.hasPrefix(needle) }) { return 2 }
            if entry.artist.contains(needle) || entry.title.contains(needle) { return 3 }
            return nil
        }
    }

    static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }
}
