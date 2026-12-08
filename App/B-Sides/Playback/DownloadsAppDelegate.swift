#if os(iOS)
import BSidesKit
import UIKit

/// When downloads finish while the app is suspended or not running, the system wakes it and
/// passes the background session's events here (#23). The session is the app's one
/// `BackgroundAudioFetcher`, which moves each finished file into the store's inbox and calls the
/// system's handler once the events are delivered.
final class DownloadsAppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
        completionHandler: @escaping () -> Void
    ) {
        guard identifier == BackgroundAudioFetcher.identifier else {
            completionHandler()
            return
        }
        // `completionHandler` comes from UIKit and is called on the main queue.
        nonisolated(unsafe) let finish = completionHandler
        AppPlayback.backgroundFetcher.handleEvents { finish() }
    }
}
#endif
