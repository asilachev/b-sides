import Foundation

/// What plays next: a two-tier queue (docs/plan.md → #10).
///
/// - **Up next** holds what the user added with "Play next" or "Add to queue". It always plays
///   first.
/// - **The source** is the album or list the music came from. It continues where it left off once
///   up next is empty.
///
/// The queue is a value: the player owns one and saves it, so it survives a relaunch (`Codable`).
/// `Item` is whatever identifies a track, such as its Plex rating key.
public struct PlayQueue<Item: Hashable & Codable & Sendable>: Hashable, Codable, Sendable {
    /// One place in the queue. The same track can be queued twice, so entries carry their own id.
    public struct Entry: Identifiable, Hashable, Codable, Sendable {
        public let id: UUID
        public let item: Item

        public init(_ item: Item, id: UUID = UUID()) {
            self.id = id
            self.item = item
        }
    }

    /// The album or list being played, in order, including what has already played.
    public private(set) var source: [Entry] = []
    /// The source entry playing now, or the last one that played before up next took over.
    public private(set) var sourceIndex: Int?
    /// What the user queued, in the order it will play.
    public private(set) var upNext: [Entry] = []
    /// The entry playing now, from either tier; `nil` before anything plays and after the end.
    public private(set) var current: Entry?
    /// How far into `current` playback is, in seconds, so a relaunch resumes mid-track.
    public var elapsed: Double = 0

    public init() {}

    /// Whether `current` comes from up next rather than the source.
    public var isPlayingUpNext: Bool {
        guard let current else { return false }
        return sourceIndex.map { source[$0].id != current.id } ?? true
    }

    /// The source entries still to play after the current one, once up next is empty.
    public var rest: ArraySlice<Entry> {
        guard let sourceIndex else { return source[...] }
        return source[(sourceIndex + 1)...]
    }

    // MARK: Starting

    /// Plays `items` as the new source from `index`. Up next is kept: the user queued it on
    /// purpose, and it plays after the current track as before.
    public mutating func play(_ items: [Item], startingAt index: Int = 0) {
        precondition(items.indices.contains(index), "Start inside the source")
        source = items.map { Entry($0) }
        sourceIndex = index
        current = source[index]
        elapsed = 0
    }

    // MARK: Adding

    /// Puts `items` at the front of up next, in their order, to play after the current track.
    public mutating func playNext(_ items: [Item]) {
        upNext.insert(contentsOf: items.map { Entry($0) }, at: 0)
    }

    /// Puts `items` at the end of up next, after everything the user already queued.
    public mutating func addToQueue(_ items: [Item]) {
        upNext.append(contentsOf: items.map { Entry($0) })
    }

    // MARK: Moving through

    /// Moves to the next entry: up next first, then the rest of the source. Returns the new
    /// current entry, or `nil` at the end, where the queue stops.
    @discardableResult
    public mutating func advance() -> Entry? {
        elapsed = 0
        if !upNext.isEmpty {
            current = upNext.removeFirst()
        } else if let next = rest.indices.first {
            sourceIndex = next
            current = source[next]
        } else {
            current = nil
        }
        return current
    }

    /// Moves to the previous entry. From an up-next entry, that's the source entry that played
    /// before it; from the source, the source entry before. At the start it stays put.
    @discardableResult
    public mutating func goBack() -> Entry? {
        elapsed = 0
        guard let sourceIndex else { return current }
        if current == nil || isPlayingUpNext {
            current = source[sourceIndex]
        } else if sourceIndex > 0 {
            self.sourceIndex = sourceIndex - 1
            current = source[sourceIndex - 1]
        }
        return current
    }

    /// Plays the entry with `id` now. In up next, the entries before it are skipped; in the rest
    /// of the source, the source jumps there and up next still plays after it.
    @discardableResult
    public mutating func jump(to id: Entry.ID) -> Entry? {
        if let index = upNext.firstIndex(where: { $0.id == id }) {
            upNext.removeFirst(index)
            return advance()
        }
        if let index = source.firstIndex(where: { $0.id == id }) {
            sourceIndex = index
            current = source[index]
            elapsed = 0
        }
        return current
    }

    // MARK: Editing

    /// Reorders up next, with the offsets a SwiftUI list's `onMove` gives.
    public mutating func moveUpNext(fromOffsets offsets: IndexSet, toOffset destination: Int) {
        upNext.move(fromOffsets: offsets, toOffset: destination)
    }

    /// Reorders the rest of the source, with offsets counted from its first entry, as a list of
    /// `rest` shows them. What already played keeps its place.
    public mutating func moveRest(fromOffsets offsets: IndexSet, toOffset destination: Int) {
        let start = rest.startIndex
        var tail = Array(rest)
        tail.move(fromOffsets: offsets, toOffset: destination)
        source.replaceSubrange(start..., with: tail)
    }

    /// Moves the entry `id` to the place of the entry `target`, as a row dragged onto another
    /// lands (#81): dragged down, it goes after the target; dragged up, before it. Both must be in
    /// the same tier, up next or the rest of the source: the current track and what already
    /// played don't move, and a drag between the tiers changes nothing. Returns whether it moved.
    @discardableResult
    public mutating func move(_ id: Entry.ID, to target: Entry.ID) -> Bool {
        guard id != target else { return false }
        if let from = upNext.firstIndex(where: { $0.id == id }),
            let to = upNext.firstIndex(where: { $0.id == target })
        {
            moveUpNext(fromOffsets: [from], toOffset: to > from ? to + 1 : to)
            return true
        }
        let rest = Array(rest)
        if let from = rest.firstIndex(where: { $0.id == id }),
            let to = rest.firstIndex(where: { $0.id == target })
        {
            moveRest(fromOffsets: [from], toOffset: to > from ? to + 1 : to)
            return true
        }
        return false
    }

    /// Removes the entry with `id` from up next or from the rest of the source. The current
    /// entry and what already played stay: skip the current one with `advance()` instead.
    public mutating func remove(_ id: Entry.ID) {
        if let index = upNext.firstIndex(where: { $0.id == id }) {
            upNext.remove(at: index)
        } else if let index = rest.firstIndex(where: { $0.id == id }) {
            source.remove(at: index)
        }
    }

    /// Empties up next; the source carries on.
    public mutating func clearUpNext() {
        upNext.removeAll()
    }
}

extension Array {
    /// Moves the elements at `offsets` so they sit before the element that was at `destination`,
    /// as SwiftUI's `onMove` describes a move (Foundation has no such method).
    fileprivate mutating func move(fromOffsets offsets: IndexSet, toOffset destination: Int) {
        let moving = offsets.map { self[$0] }
        let before = offsets.count(in: 0..<destination)
        for offset in offsets.reversed() {
            remove(at: offset)
        }
        insert(contentsOf: moving, at: destination - before)
    }
}
