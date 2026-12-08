import BSidesDemo
import Foundation
import Testing

@testable import BSidesKit

/// #90: playback follows the shelf through `ConnectModel.follow`, which sees every change and
/// never cuts a step short, so the library that becomes ready always opens.
@Suite("Following the shelf")
@MainActor
struct ConnectFollowTests {
    /// What a follower saw, step by step.
    @MainActor
    final class Steps {
        var shown: [ConnectModel.Shown] = []
        var cancelled = 0
        var readyDemos: Int {
            shown.count(where: { if case .ready(let loaded) = $0.phase { loaded.isDemo } else { false } })
        }
    }

    func waitFor(_ condition: () -> Bool) async throws {
        for _ in 0..<300 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("The condition never became true")
    }

    @Test("Following starts with what the shelf shows now, then sees the demo become ready")
    func followsFromNow() async throws {
        let model = ConnectModelTests.World().model()
        let steps = Steps()
        let following = Task { await model.follow { steps.shown.append($0) } }
        defer { following.cancel() }
        try await waitFor { !steps.shown.isEmpty }
        #expect(steps.shown.first?.phase == .starting)

        await model.start()
        await model.tryDemo()
        try await waitFor { steps.readyDemos == 1 }
        #expect(steps.shown.last == model.shown)
        #expect(steps.shown.last?.libraryGeneration == 1)
    }

    @Test("Playback opens the library that becomes ready, even when the phase changes again while opening")
    func changeWhileOpening() async throws {
        let model = ConnectModelTests.World().model()
        await model.start()
        let steps = Steps()
        let following = Task {
            await model.follow { shown in
                steps.shown.append(shown)
                guard case .ready = shown.phase else { return }
                // Opening the library takes a while; the shelf changes meanwhile.
                try? await Task.sleep(for: .milliseconds(150))
                if Task.isCancelled { steps.cancelled += 1 }
            }
        }
        defer { following.cancel() }

        await model.tryDemo()
        try await waitFor { steps.readyDemos == 1 }
        // Leave and open the demo again while the first step is still opening it.
        model.leaveDemo()
        await model.tryDemo()

        try await waitFor { steps.readyDemos == 2 }
        #expect(steps.cancelled == 0)
        #expect(steps.shown.last == model.shown)
    }

    @Test("Following stops when its task is cancelled")
    func stopsOnCancel() async throws {
        let model = ConnectModelTests.World().model()
        let steps = Steps()
        let following = Task { await model.follow { steps.shown.append($0) } }
        try await waitFor { !steps.shown.isEmpty }
        following.cancel()
        await following.value
        let seen = steps.shown.count

        await model.start()
        await model.tryDemo()
        try await Task.sleep(for: .milliseconds(50))
        #expect(steps.shown.count == seen)
    }
}
