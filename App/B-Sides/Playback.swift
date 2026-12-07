import BSidesKit
import Observation

/// Playback as the app's windows, menus and mini player see it (#22).
///
/// The seam for the `Player` (#43): until the app makes one, `player` is `nil`, and every
/// control that needs it is disabled rather than hidden, so the Mac window's layout is final.
/// Once #43 sets `player`, the Controls menu, the inspector's Play button, Space and the mini
/// player work with no other change.
@MainActor @Observable
final class Playback {
    var player: Player?

    var canPlay: Bool { player != nil }

    var isPlaying: Bool {
        switch player?.status {
        case .playing, .loading: true
        case .paused, .stopped, nil: false
        }
    }

    /// Whether anything is loaded to pause, resume or skip.
    var hasTrack: Bool {
        guard let player else { return false }
        return player.status != .stopped
    }

    /// What's playing, for the mini player.
    var track: PlayableTrack? { player?.track }

    /// Plays an album's tracks, by their rating keys, from `index`.
    func play(_ tracks: [String], startingAt index: Int = 0) async {
        guard let player, !tracks.isEmpty else { return }
        await player.play(tracks, startingAt: index)
    }

    /// Space: pauses or resumes what's loaded; with nothing loaded, plays `fallback`, the album
    /// in the middle of the shelf ("SPACE TO PLAY" in frame `Mac · Shelf`).
    func playPause(fallback: () async -> [String]) async {
        guard let player else { return }
        if hasTrack {
            await player.togglePlayPause()
        } else {
            await play(await fallback())
        }
    }

    func next() async { await player?.next() }

    func previous() async { await player?.previous() }
}
