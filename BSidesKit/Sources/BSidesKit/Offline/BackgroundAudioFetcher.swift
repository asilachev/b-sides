import Foundation
import Synchronization

/// Fetches downloads in a background `URLSession`, so they go on while the iPhone app is
/// suspended (#23).
///
/// A background session takes only delegate callbacks, so each fetch waits on its task's
/// completion. A download that finishes while the app wasn't running has no one waiting: the
/// file still moves to where it was asked to go, the task's `taskDescription`, which is the
/// store's inbox (`AudioStore.inboxFolder`), and the store adopts it when it next opens.
///
/// The token rides in the request's header, not the URL (#187); a background session keeps a
/// request's headers. Errors from here are still redacted before they're logged.
public final class BackgroundAudioFetcher: NSObject, AudioFetcher, URLSessionDownloadDelegate,
    Sendable
{
    /// The session's identifier: an isolated run's is its own, so it never takes over the
    /// owner's transfers (AGENTS.md → Running the app).
    public static var identifier: String {
        StorageLocation.isIsolated
            ? "com.silachev.bsides.downloads.isolated" : "com.silachev.bsides.downloads"
    }

    private struct State {
        var waiting: [Int: CheckedContinuation<Void, any Error>] = [:]
        /// A task whose file couldn't be moved or whose status was wrong, by task.
        var failures: [Int: any Error] = [:]
        /// What the system gave the app to call once the session's events are delivered.
        var eventsFinished: (@Sendable () -> Void)?
    }

    private let state = Mutex(State())
    // Set once in `init`, after `super.init()` makes `self` usable as the delegate, and never
    // again; that's why it may be `nonisolated(unsafe)`.
    nonisolated(unsafe) private var session: URLSession?

    public init(identifier: String = BackgroundAudioFetcher.identifier) {
        super.init()
        let configuration = URLSessionConfiguration.background(withIdentifier: identifier)
        configuration.sessionSendsLaunchEvents = true
        configuration.isDiscretionary = false
        session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }

    /// Keeps the system's handler from `application(_:handleEventsForBackgroundURLSession:…)`,
    /// to call when the session's waiting events are delivered.
    public func handleEvents(completion: @escaping @Sendable () -> Void) {
        state.withLock { $0.eventsFinished = completion }
    }

    public func fetch(_ request: URLRequest, to destination: URL) async throws {
        guard let session else { return }
        let task = session.downloadTask(with: request)
        task.taskDescription = destination.path(percentEncoded: false)
        let id = task.taskIdentifier
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                state.withLock { $0.waiting[id] = continuation }
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }

    // MARK: URLSessionDownloadDelegate

    public func urlSession(
        _ session: URLSession, downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        // The file at `location` is gone once this returns, so it moves now.
        let id = downloadTask.taskIdentifier
        if let http = downloadTask.response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            state.withLock { $0.failures[id] = AudioFetchError.status(http.statusCode) }
            return
        }
        guard let path = downloadTask.taskDescription else { return }
        let destination = URL(filePath: path)
        do {
            try FileManager.default.createDirectory(
                at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: location, to: destination)
        } catch {
            state.withLock { $0.failures[id] = error }
        }
    }

    public func urlSession(
        _ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?
    ) {
        let id = task.taskIdentifier
        let (continuation, failure) = state.withLock { state in
            (state.waiting.removeValue(forKey: id), state.failures.removeValue(forKey: id))
        }
        if let problem = error ?? failure {
            continuation?.resume(throwing: problem)
        } else {
            continuation?.resume()
        }
    }

    public func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        let finished = state.withLock { state in
            defer { state.eventsFinished = nil }
            return state.eventsFinished
        }
        guard let finished else { return }
        DispatchQueue.main.async { finished() }
    }
}
