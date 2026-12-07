import AuthenticationServices
import SwiftUI

/// plex.tv's sign-in page in the system's web authentication sheet (#55).
///
/// plex.tv's PIN flow has no redirect back to the app, so the sheet never completes by itself:
/// it stays open while `PlexSignIn` polls, and the app closes it once the PIN is approved. When the
/// user closes it, `onClose` runs, and the model stops polling.
final class WebSignIn: NSObject, ASWebAuthenticationPresentationContextProviding {
    private var session: ASWebAuthenticationSession?

    /// Opens `url`, closing any sheet already open.
    func open(_ url: URL, onClose: @escaping @MainActor () -> Void) {
        close()
        // No callback ever arrives on this scheme: plex.tv doesn't redirect in the PIN flow.
        let session = ASWebAuthenticationSession(url: url, callback: .customScheme("bsides")) {
            [weak self] _, _ in
            Task { @MainActor in
                // Ignore a sheet the app closed itself.
                guard let self, self.session != nil else { return }
                self.session = nil
                onClose()
            }
        }
        session.presentationContextProvider = self
        // Keeps plex.tv's own sign-in cookie, so a user already signed in there only approves.
        session.prefersEphemeralWebBrowserSession = false
        self.session = session
        session.start()
    }

    /// Closes the sheet, as when plex.tv approved the PIN.
    func close() {
        guard let session else { return }
        self.session = nil
        session.cancel()
    }

    var isOpen: Bool { session != nil }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        #if os(macOS)
            return NSApp.keyWindow ?? NSApp.windows.first ?? ASPresentationAnchor()
        #else
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            let windows = scenes.flatMap(\.windows)
            if let window = windows.first(where: \.isKeyWindow) ?? windows.first { return window }
            return ASPresentationAnchor(windowScene: scenes[0])
        #endif
    }
}
