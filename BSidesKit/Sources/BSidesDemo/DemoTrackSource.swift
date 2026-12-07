import AVFoundation
import BSidesKit
import Foundation

/// Plays the demo library (#43). Its tracks are made up, so there is no music to stream: each
/// track plays a file of quiet ticks as long as the track, written on first play into a cache
/// folder, so the player, Now Playing and the media keys work with no account, in the simulator
/// and in screenshots. Nothing is bundled and no outside audio is used.
public struct DemoTrackSource: TrackSource {
    public let library: DemoPlexLibrary
    public let catalog: TrackCatalog
    public let folder: URL

    public init(library: DemoPlexLibrary, catalog: TrackCatalog, folder: URL) {
        self.library = library
        self.catalog = catalog
        self.folder = folder
    }

    /// `Caches/B-Sides/Demo Audio`: the system may empty it; the files are made again.
    public static func defaultFolder() throws -> URL {
        try FileManager.default.url(
            for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        ).appending(path: "B-Sides/Demo Audio", directoryHint: .isDirectory)
    }

    public func track(for item: String) async throws -> PlayableTrack {
        let info: TrackInfo
        if let known = await catalog.info(for: item) {
            info = known
        } else {
            info = TrackInfo(try await library.track(ratingKey: item))
        }
        let seconds = info.duration ?? DemoAudio.fallbackSeconds
        let url = try DemoAudio.file(named: item, seconds: seconds, in: folder)
        return PlayableTrack(
            item: item, title: info.title, artist: info.artist, album: info.album,
            duration: seconds, streamURL: url)
    }
}

/// The demo's audio: a soft tick every two seconds, pitched by the track's key, as AAC.
enum DemoAudio {
    static let fallbackSeconds: Double = 30
    static let sampleRate: Double = 22_050
    /// Seconds between ticks, and each tick's length.
    static let tickEvery: Double = 2
    static let tickLength: Double = 0.12
    /// Quiet: a tenth of full scale.
    static let loudness: Float = 0.1

    /// The file for the track `name`, `seconds` long; written once, then reused.
    static func file(named name: String, seconds: Double, in folder: URL) throws -> URL {
        let safe = name.filter { $0.isLetter || $0.isNumber }
        let url = folder.appending(path: "demo-\(safe)-\(Int(seconds.rounded())).m4a")
        if FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) { return url }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Written aside and moved in, so a half-written file never plays.
        let partial = folder.appending(path: "partial-\(UUID().uuidString).m4a")
        defer { try? FileManager.default.removeItem(at: partial) }
        try write(to: partial, seconds: seconds, pitch: pitch(for: safe))
        do {
            try FileManager.default.moveItem(at: partial, to: url)
        } catch where FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
            // Another request wrote it first.
        }
        return url
    }

    /// A note between A4 and A5 that stays the same for a track.
    static func pitch(for name: String) -> Double {
        let step = name.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) % 12 }
        return 440 * pow(2, Double(step) / 12)
    }

    private static func write(to url: URL, seconds: Double, pitch: Double) throws {
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 32_000,
        ]
        let file = try AVAudioFile(
            forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32,
            interleaved: false)
        let chunk = AVAudioFrameCount(sampleRate)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: chunk),
            let samples = buffer.floatChannelData?[0]
        else { throw DemoAudioError.noBuffer }
        let total = Int((max(seconds, 1) * sampleRate).rounded())
        let tickFrames = Int(tickLength * sampleRate)
        let period = Int(tickEvery * sampleRate)
        var written = 0
        while written < total {
            let count = min(Int(chunk), total - written)
            for offset in 0..<count {
                let frame = written + offset
                let inTick = frame % period
                guard inTick < tickFrames else {
                    samples[offset] = 0
                    continue
                }
                // A sine with a short rise and a longer fall, so it ticks without clicking.
                let t = Double(inTick) / sampleRate
                let envelope = min(1, t / 0.005) * (1 - Double(inTick) / Double(tickFrames))
                samples[offset] = loudness * Float(envelope * sin(2 * .pi * pitch * t))
            }
            buffer.frameLength = AVAudioFrameCount(count)
            try file.write(from: buffer)
            written += count
        }
    }
}

enum DemoAudioError: Error {
    case noBuffer
}
