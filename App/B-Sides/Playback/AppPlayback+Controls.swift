import BSidesKit

/// What the Mac's menus, inspector and mini player ask of playback (#22, #70). They read the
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

    /// The album card's Shuffle (#151): shuffle on, then the album from one of `tracks` at
    /// random, the rest in a shuffled order (`PlayQueue.play`). Shuffle stays on afterwards, as
    /// the Music app's Shuffle button leaves it.
    func shuffle(album id: String, tracks: [String], from model: ConnectModel) async {
        await player.setShuffle(true)
        await play(album: id, from: model, startingAt: tracks.randomElement())
    }

    func next() async { await player.next() }

    // MARK: Volume (#70)

    /// Where the volume is kept between launches; an isolated run keeps its own (#74).
    static let volumeKey = "PlayerVolume"

    /// Sets the volume from the inspector's slider and keeps it for the next launch.
    func setVolume(_ volume: Double) {
        player.setVolume(volume)
        StorageLocation.defaults.set(player.volume, forKey: Self.volumeKey)
    }

    /// Volume Up in the Controls menu (⌘↑, as in the Mac's Music app).
    func volumeUp() {
        player.volumeUp()
        StorageLocation.defaults.set(player.volume, forKey: Self.volumeKey)
    }

    /// Volume Down in the Controls menu (⌘↓).
    func volumeDown() {
        player.volumeDown()
        StorageLocation.defaults.set(player.volume, forKey: Self.volumeKey)
    }

    func previous() async { await player.previous() }

    // MARK: Rating (#78)

    /// Rates the track `item` with `stars` (1 to 5), or clears its rating with `nil`: the server
    /// hears it through the reporter, which keeps it until the server takes it (#11); the demo
    /// keeps it for this run only.
    func rate(_ item: String, stars: Double?) async {
        session.reporter?.rate(ratingKey: item, stars: stars)
        await details?.setStars(stars, for: item)
        await onRate?(item, stars)
    }

    /// ⌥⌘→ and ⌥⌘←, as in the Mac's Music app (#96): ten seconds on or back in the track, as
    /// the seekprint's arrow keys move it (`PlaybackTimes.step`).
    func skip(by steps: Int) {
        let times = PlaybackTimes(elapsed: player.elapsed, duration: player.duration)
        guard let target = times.seconds(steppedBy: steps) else { return }
        player.seek(to: target)
    }
}
