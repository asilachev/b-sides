import Foundation
import Testing

@testable import BSidesKit

/// docs/plan.md → #10: up next plays first, then the source carries on.
@Suite("Play queue")
struct PlayQueueTests {
    /// An album of five made-up tracks, playing its first.
    private func album(startingAt index: Int = 0) -> PlayQueue<String> {
        var queue = PlayQueue<String>()
        queue.play(["a1", "a2", "a3", "a4", "a5"], startingAt: index)
        return queue
    }

    /// Advances until the queue stops, collecting what plays.
    private func playOut(_ queue: inout PlayQueue<String>) -> [String] {
        var played: [String] = []
        while let entry = queue.advance() { played.append(entry.item) }
        return played
    }

    @Test("Playing a source starts at the chosen track")
    func playStarts() {
        let queue = album(startingAt: 2)
        #expect(queue.current?.item == "a3")
        #expect(queue.rest.map(\.item) == ["a4", "a5"])
        #expect(!queue.isPlayingUpNext)
    }

    @Test("Play next goes to the front of up next, in order")
    func playNextGoesFirst() {
        var queue = album()
        queue.addToQueue(["q1"])
        queue.playNext(["n1", "n2"])
        #expect(queue.upNext.map(\.item) == ["n1", "n2", "q1"])
    }

    @Test("Add to queue goes after what the user already queued")
    func addToQueueGoesLast() {
        var queue = album()
        queue.addToQueue(["q1"])
        queue.addToQueue(["q2", "q3"])
        #expect(queue.upNext.map(\.item) == ["q1", "q2", "q3"])
    }

    @Test("Up next plays first, then the source continues where it left off")
    func upNextThenSource() {
        var queue = album(startingAt: 1)
        queue.addToQueue(["q1", "q2"])
        #expect(playOut(&queue) == ["q1", "q2", "a3", "a4", "a5"])
    }

    @Test("Up next added mid-source plays before the source's next track")
    func upNextMidSource() {
        var queue = album()
        queue.advance()
        queue.playNext(["n1"])
        #expect(queue.advance()?.item == "n1")
        #expect(queue.isPlayingUpNext)
        #expect(queue.advance()?.item == "a3")
        #expect(!queue.isPlayingUpNext)
    }

    @Test("At the end of the source the queue stops")
    func endOfSource() {
        var queue = album(startingAt: 4)
        #expect(queue.advance() == nil)
        #expect(queue.current == nil)
        #expect(queue.advance() == nil)
    }

    @Test("Tracks queued after the end still play")
    func queuedAfterEnd() {
        var queue = album(startingAt: 4)
        queue.advance()
        queue.addToQueue(["q1"])
        #expect(queue.advance()?.item == "q1")
        #expect(queue.advance() == nil)
    }

    @Test("A new source keeps up next")
    func newSourceKeepsUpNext() {
        var queue = album()
        queue.addToQueue(["q1"])
        queue.play(["b1", "b2"])
        #expect(queue.current?.item == "b1")
        #expect(playOut(&queue) == ["q1", "b2"])
    }

    @Test("Going back steps through the source, and from up next returns to the source")
    func goingBack() {
        var queue = album(startingAt: 2)
        #expect(queue.goBack()?.item == "a2")
        #expect(queue.goBack()?.item == "a1")
        #expect(queue.goBack()?.item == "a1")

        queue.playNext(["n1"])
        queue.advance()
        #expect(queue.current?.item == "n1")
        #expect(queue.goBack()?.item == "a1")
    }

    @Test("Going back after the end plays the last track again")
    func goingBackAfterEnd() {
        var queue = album(startingAt: 4)
        queue.advance()
        #expect(queue.goBack()?.item == "a5")
    }

    @Test("Jumping into up next skips the entries before it")
    func jumpIntoUpNext() throws {
        var queue = album()
        queue.addToQueue(["q1", "q2", "q3"])
        let q2 = try #require(queue.upNext.first { $0.item == "q2" })
        #expect(queue.jump(to: q2.id)?.item == "q2")
        #expect(queue.upNext.map(\.item) == ["q3"])
    }

    @Test("Jumping into the source keeps up next playing after it")
    func jumpIntoSource() throws {
        var queue = album()
        queue.addToQueue(["q1"])
        let a4 = try #require(queue.rest.first { $0.item == "a4" })
        #expect(queue.jump(to: a4.id)?.item == "a4")
        #expect(playOut(&queue) == ["q1", "a5"])
    }

    @Test("Reordering up next uses list offsets")
    func reorderUpNext() {
        var queue = album()
        queue.addToQueue(["q1", "q2", "q3"])
        queue.moveUpNext(fromOffsets: [2], toOffset: 0)
        #expect(queue.upNext.map(\.item) == ["q3", "q1", "q2"])
        queue.moveUpNext(fromOffsets: [0, 1], toOffset: 3)
        #expect(queue.upNext.map(\.item) == ["q2", "q3", "q1"])
    }

    @Test("Reordering the rest of the source leaves what played in place")
    func reorderRest() {
        var queue = album(startingAt: 1)
        queue.moveRest(fromOffsets: [2], toOffset: 0)
        #expect(queue.source.map(\.item) == ["a1", "a2", "a5", "a3", "a4"])
        #expect(queue.current?.item == "a2")
        #expect(playOut(&queue) == ["a5", "a3", "a4"])
    }

    @Test("Removing works in both tiers, never on the current track or what played")
    func removing() throws {
        var queue = album(startingAt: 1)
        queue.addToQueue(["q1", "q2"])
        let q1 = try #require(queue.upNext.first)
        let a4 = try #require(queue.rest.first { $0.item == "a4" })
        queue.remove(q1.id)
        queue.remove(a4.id)
        #expect(queue.upNext.map(\.item) == ["q2"])
        #expect(queue.rest.map(\.item) == ["a3", "a5"])

        let played = queue.source[0]
        let current = try #require(queue.current)
        queue.remove(played.id)
        queue.remove(current.id)
        #expect(queue.source.count == 4)
        #expect(queue.current == current)
    }

    @Test("The same track can be queued twice and removed once")
    func duplicates() throws {
        var queue = album()
        queue.addToQueue(["q1", "q1"])
        let first = try #require(queue.upNext.first)
        queue.remove(first.id)
        #expect(queue.upNext.map(\.item) == ["q1"])
    }

    @Test("Clearing up next lets the source carry on")
    func clearUpNext() {
        var queue = album(startingAt: 3)
        queue.addToQueue(["q1"])
        queue.clearUpNext()
        #expect(playOut(&queue) == ["a5"])
    }

    @Test("The queue and the position survive a relaunch")
    func survivesRelaunch() throws {
        var queue = album(startingAt: 1)
        queue.addToQueue(["q1"])
        queue.advance()
        queue.elapsed = 42.5

        let saved = try JSONEncoder().encode(queue)
        var restored = try JSONDecoder().decode(PlayQueue<String>.self, from: saved)
        #expect(restored == queue)
        #expect(restored.current?.item == "q1")
        #expect(restored.elapsed == 42.5)
        #expect(playOut(&restored) == ["a3", "a4", "a5"])
    }

    @Test("A row dragged onto another takes its place, after it going down and before it going up (#81)")
    func dragReorders() {
        var queue = album(startingAt: 1)
        queue.addToQueue(["q1", "q2", "q3"])
        let q = queue.upNext.map(\.id)
        do { let moved = queue.move(q[0], to: q[2]); #expect(moved) }
        #expect(queue.upNext.map(\.item) == ["q2", "q3", "q1"])
        do { let moved = queue.move(q[0], to: q[1]); #expect(moved) }
        #expect(queue.upNext.map(\.item) == ["q1", "q2", "q3"])

        let rest = queue.rest.map(\.id)
        do { let moved = queue.move(rest[2], to: rest[0]); #expect(moved) }
        #expect(queue.rest.map(\.item) == ["a5", "a3", "a4"])
        do { let moved = queue.move(rest[2], to: rest[1]); #expect(moved) }
        #expect(queue.rest.map(\.item) == ["a3", "a4", "a5"])
        // What plays still follows: up next, then the rest of the source.
        #expect(playOut(&queue) == ["q1", "q2", "q3", "a3", "a4", "a5"])
    }

    @Test("The current track, what played, and a drag between the tiers don't move")
    func dragKeepsTheFixedPlaces() {
        var queue = album(startingAt: 2)
        queue.addToQueue(["q1"])
        let before = queue
        let played = queue.source[0].id
        let current = queue.source[2].id
        let next = queue.rest.first!.id
        do { let moved = queue.move(played, to: next); #expect(!moved) }
        do { let moved = queue.move(next, to: current); #expect(!moved) }
        do { let moved = queue.move(next, to: played); #expect(!moved) }
        do { let moved = queue.move(queue.upNext[0].id, to: next); #expect(!moved) }
        do { let moved = queue.move(next, to: next); #expect(!moved) }
        #expect(queue == before)
    }

    @Test("Moving to another track starts it from the beginning")
    func elapsedResets() {
        var queue = album()
        queue.elapsed = 30
        queue.advance()
        #expect(queue.elapsed == 0)
    }
}
