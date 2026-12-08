import AVFoundation
import os

/// The real `AudioEngine` (#9): an `AVQueuePlayer` holding the current item and the next one,
/// so AVFoundation moves between them with no gap.
///
/// Kept thin on purpose: it needs real audio, so tests can't reach it, and every decision about
/// what plays lives in `Player`. AirPlay needs nothing here: `allowsExternalPlayback` is on by
/// default and the system picker routes the audio.
@MainActor
public final class QueuePlayerEngine: AudioEngine {
    public var onEvent: ((AudioEngineEvent) -> Void)?

    private let player = AVQueuePlayer()
    private var current: Loaded?
    private var next: Loaded?
    /// Where to seek once the current item is ready; AVFoundation can't seek before that.
    private var pendingSeek: Double?
    private var timeObserver: Any?
    private var endObservers: [any NSObjectProtocol] = []
    private var playingObservation: NSKeyValueObservation?

    private struct Loaded {
        let id: UUID
        let item: AVPlayerItem
        let statusObservation: NSKeyValueObservation
    }

    public init() {
        player.actionAtItemEnd = .advance
        #if os(iOS)
            AudioSession.configure()
        #endif
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main
        ) { [weak self] time in
            MainActor.assumeIsolated { self?.reportProgress(time.seconds) }
        }
        let center = NotificationCenter.default
        endObservers = [
            center.addObserver(
                forName: AVPlayerItem.didPlayToEndTimeNotification, object: nil, queue: .main
            ) { [weak self] note in
                guard let item = note.object as? AVPlayerItem else { return }
                let id = ObjectIdentifier(item)
                MainActor.assumeIsolated { self?.itemEnded(id) }
            },
            center.addObserver(
                forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: nil, queue: .main
            ) { [weak self] note in
                guard let item = note.object as? AVPlayerItem else { return }
                let id = ObjectIdentifier(item)
                let message = (item.error ?? (note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? any Error))
                    .map { "\($0)" } ?? "unknown error"
                MainActor.assumeIsolated { self?.itemFailed(id, message: message) }
            },
        ]
        playingObservation = player.observe(\.timeControlStatus) { [weak self] player, _ in
            let playing = player.timeControlStatus != .paused
            Task { @MainActor in self?.onEvent?(.playingChanged(playing)) }
        }
    }

    isolated deinit {
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        endObservers.forEach(NotificationCenter.default.removeObserver)
    }

    public func load(_ item: AudioEngineItem, startingAt seconds: Double, next: AudioEngineItem?) {
        player.removeAllItems()
        self.next = nil
        current = makeLoaded(item)
        pendingSeek = seconds > 0 ? seconds : nil
        if let current { player.insert(current.item, after: nil) }
        setNext(next)
    }

    public func setNext(_ item: AudioEngineItem?) {
        if let next { player.remove(next.item) }
        next = item.map(makeLoaded)
        if let next, let current { player.insert(next.item, after: current.item) }
    }

    public func play() {
        #if os(iOS)
            AudioSession.activate()
        #endif
        player.play()
    }

    public func pause() {
        player.pause()
    }

    public func seek(to seconds: Double) {
        guard let current else { return }
        if current.item.status == .readyToPlay {
            player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600))
        } else {
            pendingSeek = seconds
        }
    }

    public func setVolume(_ volume: Float) {
        // The queue player's own volume, so it holds across items and the system's output
        // volume stays the user's.
        player.volume = volume
    }

    public func stop() {
        player.pause()
        player.removeAllItems()
        current = nil
        next = nil
        pendingSeek = nil
    }

    // MARK: Observing

    private func makeLoaded(_ item: AudioEngineItem) -> Loaded {
        let playerItem = AVPlayerItem(asset: Self.asset(for: item))
        let id = item.id
        let observation = playerItem.observe(\.status) { [weak self] playerItem, _ in
            let status = playerItem.status
            let message = playerItem.error.map { "\($0)" } ?? "unknown error"
            Task { @MainActor in self?.itemStatusChanged(id, status: status, message: message) }
        }
        return Loaded(id: item.id, item: playerItem, statusObservation: observation)
    }

    /// The asset for `item`, its headers sent with every request (#187).
    ///
    /// `AVURLAssetHTTPHeaderFieldsKey` isn't in Apple's public headers: it's the option apps
    /// have used since iOS 8 to send headers with an `AVURLAsset`'s requests, and the only one
    /// that doesn't route the stream through an `AVAssetResourceLoaderDelegate` (which takes
    /// custom schemes only, and would fetch the file itself). The risk: Apple may stop honouring
    /// it, or review may object; then direct streams answer 401 and fail loudly, and the fix is
    /// the resource loader (docs/research.md → Token in a header). A file on disk takes no
    /// headers.
    static func asset(for item: AudioEngineItem) -> AVURLAsset {
        guard !item.headers.isEmpty, !item.url.isFileURL else { return AVURLAsset(url: item.url) }
        return AVURLAsset(url: item.url, options: [headerFieldsKey: item.headers.fields])
    }

    /// The key's name as AVFoundation spells it.
    static let headerFieldsKey = "AVURLAssetHTTPHeaderFieldsKey"

    private func itemStatusChanged(_ id: UUID, status: AVPlayerItem.Status, message: String) {
        switch status {
        case .readyToPlay:
            if id == current?.id, let seconds = pendingSeek {
                pendingSeek = nil
                player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600))
            }
        case .failed:
            onEvent?(.failed(id, message: message))
        default:
            break
        }
    }

    private func itemEnded(_ item: ObjectIdentifier) {
        guard let ended = current, ObjectIdentifier(ended.item) == item else { return }
        current = next
        next = nil
        if let current {
            onEvent?(.advanced(to: current.id))
        } else {
            onEvent?(.ended)
        }
    }

    private func itemFailed(_ item: ObjectIdentifier, message: String) {
        for loaded in [current, next].compactMap(\.self) where ObjectIdentifier(loaded.item) == item {
            onEvent?(.failed(loaded.id, message: message))
        }
    }

    private func reportProgress(_ seconds: Double) {
        guard let item = current?.item, seconds.isFinite else { return }
        let duration = item.duration.seconds
        onEvent?(.progress(elapsed: seconds, duration: duration.isFinite ? duration : nil))
    }
}

#if os(iOS)
    /// The iPhone's audio session: `.playback` keeps music going in the background and with the
    /// screen locked (with the `audio` background mode, App/B-Sides.xcodeproj); long-form audio
    /// lets AirPlay take the whole session.
    enum AudioSession {
        private static let logger = Logger(subsystem: "com.silachev.bsides", category: "playback")

        static func configure() {
            do {
                try AVAudioSession.sharedInstance()
                    .setCategory(.playback, mode: .default, policy: .longFormAudio)
            } catch {
                logger.error("Couldn't set the audio session's category: \(error)")
            }
        }

        static func activate() {
            do {
                try AVAudioSession.sharedInstance().setActive(true)
            } catch {
                logger.error("Couldn't activate the audio session: \(error)")
            }
        }
    }
#endif
