import Foundation

/// What the player asks the audio hardware to do (#9). `QueuePlayerEngine` does it with
/// AVFoundation; tests drive `Player` with a fake, so the queue logic runs without audio.
///
/// The engine holds at most two items: the one playing and the next one, loaded ahead so the
/// change between tracks has no gap. It knows nothing of the queue; the player tells it what comes
/// next and listens for `AudioEngineEvent`s.
@MainActor
public protocol AudioEngine: AnyObject {
    /// Where the engine reports what happened. The player sets it once.
    var onEvent: ((AudioEngineEvent) -> Void)? { get set }

    /// Drops whatever was loaded and loads `item`, `seconds` in, with `next` queued after it.
    /// Doesn't start playing: call `play()`.
    func load(_ item: AudioEngineItem, startingAt seconds: Double, next: AudioEngineItem?)
    /// Replaces the item queued after the current one, or clears it with `nil`.
    func setNext(_ item: AudioEngineItem?)
    func play()
    func pause()
    func seek(to seconds: Double)
    /// How loud to play, from 0 (silent) to 1 (full), for every item from now on (#70).
    func setVolume(_ volume: Float)
    /// Stops and unloads everything.
    func stop()
}

/// One stream for the engine, tagged with the queue entry it plays.
public struct AudioEngineItem: Hashable, Sendable {
    public let id: UUID
    public let url: URL
    /// What the request for `url` sends, such as the Plex token (#187).
    public let headers: StreamHeaders

    public init(id: UUID, url: URL, headers: StreamHeaders = .none) {
        self.id = id
        self.url = url
        self.headers = headers
    }
}

public enum AudioEngineEvent: Hashable, Sendable {
    /// Where playback is in the current item, a few times a second.
    case progress(elapsed: Double, duration: Double?)
    /// The current item played to its end and the queued next one, `id`, took over with no gap.
    case advanced(to: UUID)
    /// The current item played to its end with nothing queued after it.
    case ended
    /// The item `id` couldn't load or play. The message may hold the stream URL, token and all:
    /// the player redacts it before showing or logging it.
    case failed(UUID, message: String)
    /// The engine started or stopped on its own, such as for a phone call or unplugged headphones.
    case playingChanged(Bool)
}
