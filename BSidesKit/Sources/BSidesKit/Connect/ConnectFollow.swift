import Observation

extension ConnectModel {
    /// What the shelf shows, for whoever follows it: the phase and which library it reads from.
    public struct Shown: Hashable, Sendable {
        public var phase: ConnectPhase
        /// `libraryGeneration`: a server answering behind a shelf opened from the cache changes
        /// the library without changing the phase.
        public var libraryGeneration: Int
    }

    public var shown: Shown { Shown(phase: phase, libraryGeneration: libraryGeneration) }

    /// Calls `step` with what the shelf shows now and again after every change, until the calling
    /// task is cancelled. Steps run one at a time and each runs to its end: a change while one
    /// runs waits for it, and the next step gets the latest state.
    ///
    /// Playback follows the model this way rather than from a view's `.task(id:)`, which on the
    /// Mac sometimes never restarted once the phase turned `.ready`, so the library never opened
    /// and Play found no source (#90).
    public func follow(_ step: @MainActor (Shown) async -> Void) async {
        for await shown in Observations({ self.shown }) {
            await step(shown)
        }
    }
}
