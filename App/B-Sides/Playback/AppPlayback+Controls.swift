import BSidesKit

/// What the Mac's menus, inspector and mini player ask of playback (#22). They read the
/// `Player`'s state, which is observable, so they follow it.
extension AppPlayback {
    var isPlaying: Bool {
        switch player.status {
        case .playing, .loading: true
        case .paused, .stopped: false
        }
    }

    /// Whether anything is queued to pause, resume or skip.
    var hasTrack: Bool { player.queue.current != nil }

    /// What's playing, for the mini player.
    var track: PlayableTrack? { player.track }

    /// Space: pauses or resumes what's queued; with nothing queued, plays `album`, the one in
    /// the middle of the shelf ("SPACE TO PLAY" in frame `Mac · Shelf`).
    func playPause(orPlay album: String?, from model: ConnectModel) async {
        if hasTrack {
            await player.togglePlayPause()
        } else if let album {
            await play(album: album, from: model)
        }
    }

    func next() async { await player.next() }

    func previous() async { await player.previous() }
}
