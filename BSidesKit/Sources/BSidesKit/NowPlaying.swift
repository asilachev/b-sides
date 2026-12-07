import Foundation
import MediaPlayer
import Observation

/// Shows the player on the lock screen, in Control Center and in the Mac's Now Playing, and
/// takes their controls and the headphones' (#9). It watches `Player` and only passes commands
/// on, so all the playback rules stay in `Player`.
@MainActor
public final class NowPlaying {
    private let player: Player
    private var watching: Task<Void, Never>?
    private var shown: Snapshot?

    /// What the system shows, read from the player.
    struct Snapshot: Hashable {
        var track: PlayableTrack?
        var status: Player.Status
        var elapsed: Double
        var duration: Double?
    }

    public init(player: Player) {
        self.player = player
        registerCommands()
        watching = Task { [weak self] in
            let snapshots = Observations { @MainActor [player] in
                Snapshot(
                    track: player.track, status: player.status, elapsed: player.elapsed,
                    duration: player.duration
                )
            }
            for await snapshot in snapshots {
                self?.update(snapshot)
            }
        }
    }

    isolated deinit {
        watching?.cancel()
    }

    /// The Now Playing dictionary for `snapshot`, or `nil` when nothing is loaded.
    static func info(for snapshot: Snapshot) -> [String: Any]? {
        guard let track = snapshot.track else { return nil }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artist,
            MPMediaItemPropertyAlbumTitle: track.album,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: snapshot.elapsed,
            MPNowPlayingInfoPropertyPlaybackRate: snapshot.status == .playing ? 1.0 : 0.0,
        ]
        if let duration = snapshot.duration {
            info[MPMediaItemPropertyPlaybackDuration] = duration
        }
        return info
    }

    /// Whether the system needs new info: anything but time moving on as it extrapolates
    /// itself, so a seek counts but the ticks of normal playback don't.
    static func needsUpdate(from old: Snapshot?, to new: Snapshot) -> Bool {
        guard let old else { return true }
        var steady = old
        steady.elapsed = new.elapsed
        guard steady == new else { return true }
        // Allow for the ticks between snapshots (about 0.5 s) and some jitter.
        let expected = old.status == .playing ? 0.5 : 0
        return abs(new.elapsed - old.elapsed - expected) > 1.5
    }

    private func update(_ snapshot: Snapshot) {
        guard Self.needsUpdate(from: shown, to: snapshot) else {
            shown?.elapsed = snapshot.elapsed
            return
        }
        shown = snapshot
        let center = MPNowPlayingInfoCenter.default()
        center.nowPlayingInfo = Self.info(for: snapshot)
        #if os(macOS)
            // The Mac shows the state from here rather than from the playback rate.
            center.playbackState =
                switch snapshot.status {
                case .playing, .loading: .playing
                case .paused: .paused
                case .stopped: .stopped
                }
        #endif
    }

    private func registerCommands() {
        let commands = MPRemoteCommandCenter.shared()
        commands.playCommand.addTarget { [weak player] _ in
            Task { @MainActor in await player?.resume() }
            return .success
        }
        commands.pauseCommand.addTarget { [weak player] _ in
            Task { @MainActor in player?.pause() }
            return .success
        }
        commands.togglePlayPauseCommand.addTarget { [weak player] _ in
            Task { @MainActor in await player?.togglePlayPause() }
            return .success
        }
        commands.nextTrackCommand.addTarget { [weak player] _ in
            Task { @MainActor in await player?.next() }
            return .success
        }
        commands.previousTrackCommand.addTarget { [weak player] _ in
            Task { @MainActor in await player?.previous() }
            return .success
        }
        commands.changePlaybackPositionCommand.addTarget { [weak player] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else {
                return .commandFailed
            }
            let seconds = event.positionTime
            Task { @MainActor in player?.seek(to: seconds) }
            return .success
        }
    }
}
