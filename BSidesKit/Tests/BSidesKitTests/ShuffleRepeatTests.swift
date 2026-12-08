import Foundation
import Testing

@testable import BSidesKit

/// The same "random" numbers every run, so a shuffle's order can be checked (SplitMix64).
struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// docs/design.md → The queue → Shuffle and repeat (#77).
@Suite("Shuffle and repeat")
struct ShuffleRepeatTests {
    private let tracks = (1...10).map { "a\($0)" }

    private func album(startingAt index: Int = 0) -> PlayQueue<String> {
        var queue = PlayQueue<String>()
        queue.play(tracks, startingAt: index)
        return queue
    }

    private func playOut(_ queue: inout PlayQueue<String>, limit: Int = 30) -> [String] {
        var played: [String] = []
        while played.count < limit, let entry = queue.advanceAfterEnd() { played.append(entry.item) }
        return played
    }

    // MARK: Shuffle

    @Test("Shuffle reorders the rest of the source and keeps the current track and what played")
    func shuffleReordersTheRest() {
        var queue = album(startingAt: 3)
        var generator = SeededGenerator(seed: 7)
        queue.setShuffle(true, using: &generator)
        #expect(queue.isShuffled)
        #expect(queue.current?.item == "a4")
        #expect(queue.source.prefix(4).map(\.item) == ["a1", "a2", "a3", "a4"])
        let rest = queue.rest.map(\.item)
        #expect(Set(rest) == Set(tracks.suffix(6)))
        #expect(rest != Array(tracks.suffix(6)))
    }

    @Test("Shuffle leaves up next in the order the user queued it")
    func shuffleKeepsUpNext() {
        var queue = album()
        queue.addToQueue(["q1", "q2", "q3"])
        var generator = SeededGenerator(seed: 1)
        queue.setShuffle(true, using: &generator)
        #expect(queue.upNext.map(\.item) == ["q1", "q2", "q3"])
        #expect(Array(playOut(&queue).prefix(3)) == ["q1", "q2", "q3"])
    }

    @Test("Turning shuffle off plays what's left in the album's order")
    func unshuffleRestoresOrder() {
        var queue = album()
        var generator = SeededGenerator(seed: 3)
        queue.setShuffle(true, using: &generator)
        let shuffled = queue.rest.map(\.item)
        queue.advance()
        queue.advance()
        queue.setShuffle(false)
        #expect(!queue.isShuffled)
        let left = Set(shuffled.dropFirst(2))
        #expect(queue.rest.map(\.item) == tracks.filter(left.contains))
        // The current track stays where it is.
        #expect(queue.current?.item == shuffled[1])
    }

    @Test("Playing an album while shuffled starts with the chosen track, then all the others")
    func playWhileShuffled() {
        var queue = PlayQueue<String>()
        var generator = SeededGenerator(seed: 11)
        queue.setShuffle(true, using: &generator)
        queue.play(tracks, startingAt: 4, using: &generator)
        #expect(queue.current?.item == "a5")
        #expect(queue.sourceIndex == 0)
        #expect(Set(queue.rest.map(\.item)) == Set(tracks).subtracting(["a5"]))
        #expect(queue.rest.count == 9)
        queue.setShuffle(false)
        #expect(queue.rest.map(\.item) == tracks.filter { $0 != "a5" })
    }

    @Test("A cleared queue keeps shuffle and repeat")
    func clearKeepsTheModes() {
        var queue = album()
        queue.setShuffle(true)
        queue.repeatMode = .all
        queue.clear()
        #expect(queue.current == nil)
        #expect(queue.source.isEmpty)
        #expect(queue.isShuffled)
        #expect(queue.repeatMode == .all)
    }

    // MARK: Repeat

    @Test("The repeat button cycles off, all, one")
    func repeatCycles() {
        #expect(PlayQueue<String>.RepeatMode.off.next == .all)
        #expect(PlayQueue<String>.RepeatMode.all.next == .one)
        #expect(PlayQueue<String>.RepeatMode.one.next == .off)
    }

    @Test("Repeat off stops at the end of the source")
    func repeatOffStops() {
        var queue = album(startingAt: 8)
        #expect(playOut(&queue) == ["a10"])
        #expect(queue.current == nil)
    }

    @Test("Repeat all starts the source again from its top, after up next")
    func repeatAllWraps() {
        var queue = album(startingAt: 8)
        queue.repeatMode = .all
        queue.addToQueue(["q1"])
        #expect(Array(playOut(&queue).prefix(4)) == ["q1", "a10", "a1", "a2"])
    }

    @Test("Repeat all goes round with Next too, and Back from the first track to the last")
    func repeatAllNextAndBack() {
        var queue = album(startingAt: 9)
        queue.repeatMode = .all
        #expect(queue.advance()?.item == "a1")
        #expect(queue.goBack()?.item == "a10")
    }

    @Test("Repeat one plays the track again when it ends, but Next moves on")
    func repeatOnePlaysAgain() {
        var queue = album(startingAt: 2)
        queue.repeatMode = .one
        let current = queue.current
        queue.elapsed = 100
        #expect(queue.advanceAfterEnd() == current)
        #expect(queue.elapsed == 0)
        #expect(queue.advance()?.item == "a4")
    }

    // MARK: Saving

    @Test("Shuffle and repeat are saved with the queue")
    func modesSurviveRelaunch() throws {
        var queue = album(startingAt: 2)
        var generator = SeededGenerator(seed: 5)
        queue.setShuffle(true, using: &generator)
        queue.repeatMode = .one
        var restored = try JSONDecoder().decode(
            PlayQueue<String>.self, from: JSONEncoder().encode(queue))
        #expect(restored == queue)
        restored.setShuffle(false)
        #expect(restored.rest.map(\.item) == Array(tracks.suffix(7)))
    }

    @Test("A queue saved before shuffle and repeat still loads, with both off")
    func queueFromBeforeLoads() throws {
        // `queue.json` as #10 wrote it: no shuffle, no repeat.
        let old = Data(
            """
            {"source":[{"id":"6A1D2C2E-0B7B-4C59-9A47-1F7F8B0C0001","item":"a1"},
            {"id":"6A1D2C2E-0B7B-4C59-9A47-1F7F8B0C0002","item":"a2"},
            {"id":"6A1D2C2E-0B7B-4C59-9A47-1F7F8B0C0003","item":"a3"}],
            "sourceIndex":1,
            "upNext":[{"id":"6A1D2C2E-0B7B-4C59-9A47-1F7F8B0C0009","item":"q1"}],
            "current":{"id":"6A1D2C2E-0B7B-4C59-9A47-1F7F8B0C0002","item":"a2"},
            "elapsed":42.5}
            """.utf8)
        var queue = try JSONDecoder().decode(PlayQueue<String>.self, from: old)
        #expect(!queue.isShuffled)
        #expect(queue.repeatMode == .off)
        #expect(queue.current?.item == "a2")
        #expect(queue.elapsed == 42.5)
        #expect(playOut(&queue) == ["q1", "a3"])
    }

    @Test("A repeat mode this version doesn't know loads as off rather than losing the queue")
    func unknownRepeatModeLoads() throws {
        let saved = Data(
            """
            {"source":[],"upNext":[],"elapsed":0,"isShuffled":true,"repeatMode":"sometimes"}
            """.utf8)
        let queue = try JSONDecoder().decode(PlayQueue<String>.self, from: saved)
        #expect(queue.repeatMode == .off)
        #expect(queue.isShuffled)
    }
}
