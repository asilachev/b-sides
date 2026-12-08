import Foundation

/// A track's lyrics for Now Playing's Lyrics tab (#80): synced, with the second each line starts,
/// or plain text.
///
/// Plex serves a lyrics `Stream` (`streamType` 4) as the file it came from: LRC for timed lyrics
/// and plain text for the rest, or, for a client that asks `format=xml`, as `Line` elements with
/// `startOffset` in milliseconds (docs/research.md → Plex API → Lyrics). `parse` reads all three.
public struct Lyrics: Hashable, Sendable {
    public struct Line: Hashable, Sendable {
        /// Where the line starts, in seconds; `nil` for plain lyrics.
        public var start: Double?
        /// The words; empty for a pause between verses.
        public var text: String

        public init(start: Double?, text: String) {
            self.start = start
            self.text = text
        }
    }

    public var lines: [Line]

    public init(lines: [Line]) {
        self.lines = lines
    }

    /// Whether every line knows when it starts, so the current one can be marked.
    public var isSynced: Bool {
        !lines.isEmpty && lines.allSatisfy { $0.start != nil }
    }

    /// The line playing at `seconds`: the last one that started by then; `nil` before the first
    /// line and for plain lyrics.
    public func currentLine(at seconds: Double) -> Int? {
        guard isSynced else { return nil }
        return lines.lastIndex { ($0.start ?? .infinity) <= seconds }
    }

    // MARK: Reading

    /// Reads lyrics as Plex serves them: XML with `Line`s, LRC, or plain text. `nil` when there
    /// are no words at all.
    public static func parse(_ text: String) -> Lyrics? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let lyrics =
            if trimmed.hasPrefix("<") {
                PlexLyricsXML.parse(Data(trimmed.utf8))
            } else {
                parseLRC(trimmed) ?? plain(trimmed)
            }
        guard let lyrics, lyrics.lines.contains(where: { !$0.text.isEmpty }) else { return nil }
        return lyrics
    }

    /// Plain text: one line per line, runs of blank lines kept as one pause.
    static func plain(_ text: String) -> Lyrics {
        var lines: [Line] = []
        for raw in text.components(separatedBy: .newlines) {
            let words = raw.trimmingCharacters(in: .whitespaces)
            if words.isEmpty, lines.last?.text.isEmpty ?? true { continue }
            lines.append(Line(start: nil, text: words))
        }
        while lines.last?.text.isEmpty == true { lines.removeLast() }
        return Lyrics(lines: lines)
    }

    /// LRC (en.wikipedia.org/wiki/LRC_(file_format)): `[mm:ss.xx]words`, a line with several
    /// stamps sung at each, `[offset:±ms]` moving them all, other tags such as `[ar:…]` left out,
    /// and Enhanced LRC's word stamps `<mm:ss.xx>` dropped from the words. `nil` when no line
    /// has a stamp, so the text reads as plain.
    static func parseLRC(_ text: String) -> Lyrics? {
        let stamp = /\[(\d{1,3}):(\d{1,2}(?:[.:]\d{1,3})?)\]/
        let wordStamp = /<\d{1,3}:\d{1,2}(?:[.:]\d{1,3})?>/
        let offsetTag = /(?i)^\[offset:\s*([+-]?\d+)\s*\]$/
        var offset = 0.0
        var lines: [(start: Double, order: Int, text: String)] = []
        for raw in text.components(separatedBy: .newlines) {
            var rest = Substring(raw.trimmingCharacters(in: .whitespaces))
            if let match = rest.wholeMatch(of: offsetTag), let ms = Double(match.output.1) {
                // A positive offset shows the lyrics sooner.
                offset = -ms / 1000
                continue
            }
            var starts: [Double] = []
            while let match = rest.prefixMatch(of: stamp) {
                let minutes = Double(match.output.1) ?? 0
                let seconds = Double(match.output.2.replacing(":", with: ".")) ?? 0
                starts.append(minutes * 60 + seconds)
                rest = rest[match.range.upperBound...]
            }
            guard !starts.isEmpty else { continue }
            let words = String(rest).replacing(wordStamp, with: "").trimmingCharacters(in: .whitespaces)
            for start in starts { lines.append((start, lines.count, words)) }
        }
        guard !lines.isEmpty else { return nil }
        let sorted = lines.sorted { ($0.start, $0.order) < ($1.start, $1.order) }
        return Lyrics(lines: sorted.map { Line(start: max(0, $0.start + offset), text: $0.text) })
    }
}

/// Plex's lyrics as XML (`format=xml`): `<Lyrics><Line startOffset="12340"><Span text="…"/>
/// </Line>…</Lyrics>`. Medium-low confidence in the shape (docs/research.md → Plex API →
/// Lyrics), so a line's own `text` and its character data count too, and a line without
/// `startOffset` makes the lyrics plain.
private final class PlexLyricsXML: NSObject, XMLParserDelegate {
    private var lines: [Lyrics.Line] = []
    private var inLine = false
    private var start: Double?
    private var words = ""

    static func parse(_ data: Data) -> Lyrics? {
        let reader = PlexLyricsXML()
        let parser = XMLParser(data: data)
        parser.delegate = reader
        guard parser.parse() else { return nil }
        let lyrics = Lyrics(lines: reader.lines)
        // Synced only when every line has its start; else all of it reads as plain.
        if lyrics.isSynced { return lyrics }
        return Lyrics(lines: lyrics.lines.map { Lyrics.Line(start: nil, text: $0.text) })
    }

    func parser(
        _ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
        qualifiedName: String?, attributes: [String: String] = [:]
    ) {
        switch name {
        case "Line":
            inLine = true
            start = attributes["startOffset"].flatMap(Double.init).map { $0 / 1000 }
            words = attributes["text"] ?? ""
        case "Span" where inLine:
            words += attributes["text"] ?? ""
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inLine { words += string }
    }

    func parser(
        _ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?
    ) {
        guard name == "Line" else { return }
        inLine = false
        lines.append(Lyrics.Line(start: start, text: words.trimmingCharacters(in: .whitespacesAndNewlines)))
    }
}
