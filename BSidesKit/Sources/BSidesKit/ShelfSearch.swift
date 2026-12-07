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
        let needle = fold(query).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return nil }
        var best: (index: Int, rank: Int)?
        for (index, album) in albums.enumerated() {
            guard let rank = rank(of: needle, artist: fold(album.artist), title: fold(album.title)) else { continue }
            if best.map({ rank < $0.rank }) ?? true {
                best = (index, rank)
                if rank == 0 { break }
            }
        }
        return best?.index
    }

    /// 0 for an artist prefix, 1 a title prefix, 2 a word prefix in either, 3 anywhere.
    static func rank(of needle: String, artist: String, title: String) -> Int? {
        if artist.hasPrefix(needle) { return 0 }
        if title.hasPrefix(needle) { return 1 }
        let words = (artist + " " + title).split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        if words.contains(where: { $0.hasPrefix(needle) }) { return 2 }
        if artist.contains(needle) || title.contains(needle) { return 3 }
        return nil
    }

    static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }
}
