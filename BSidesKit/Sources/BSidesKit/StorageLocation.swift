import Foundation

/// Where the app keeps what it saves: the Keychain service, the defaults and the two folders.
///
/// A debug run started with `-BSidesIsolatedData <folder>` keeps everything in that folder, under
/// its own Keychain service and defaults suite, so automated runs never read or change the
/// owner's token, saved library, queue or caches (AGENTS.md → Running the app, #74).
public enum StorageLocation {
    /// The isolated run's folder, or `nil` for the app's real places. The app sets it once at
    /// launch, before anything reads it, and never changes it again; that's why it may be
    /// `nonisolated(unsafe)` (Swift has no set-once global).
    public nonisolated(unsafe) static var isolatedRoot: URL?

    /// Whether this run is isolated from the owner's data.
    public static var isIsolated: Bool { isolatedRoot != nil }

    /// `Application Support`, or the isolated run's copy of it.
    public static func applicationSupport() throws -> URL {
        try folder(.applicationSupportDirectory, isolatedName: "Application Support", root: isolatedRoot)
    }

    /// `Caches`, or the isolated run's copy of it.
    public static func caches() throws -> URL {
        try folder(.cachesDirectory, isolatedName: "Caches", root: isolatedRoot)
    }

    /// The Keychain service the token and client identifier are saved under.
    public static var keychainService: String { keychainService(isolated: isIsolated) }

    static func keychainService(isolated: Bool) -> String {
        isolated ? "com.silachev.bsides.isolated" : "com.silachev.bsides"
    }

    /// The defaults the saved library choice and the queue's library live in.
    public static var defaults: UserDefaults {
        guard isIsolated, let suite = UserDefaults(suiteName: "com.silachev.bsides.isolated")
        else { return .standard }
        return suite
    }

    /// Why an isolated run couldn't keep its files in `root`, or `nil` when it can.
    ///
    /// It creates the folders the run saves into and writes a file in each, as the run will. A
    /// sandboxed Mac build may only write inside its container, so a folder outside it, such as
    /// an agent's scratchpad, is refused and the run would otherwise save nothing without a word
    /// (AGENTS.md → Running the app, #105).
    public static func problem(isolatedRoot root: URL) -> String? {
        for name in ["Application Support", "Caches"] {
            let url = root.appending(path: name, directoryHint: .isDirectory)
            let probe = url.appending(path: ".bsides-write-check")
            do {
                try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
                try Data().write(to: probe)
                try FileManager.default.removeItem(at: probe)
            } catch {
                return "-BSidesIsolatedData can't write \(url.path(percentEncoded: false)) "
                    + "(\(error.localizedDescription)). A sandboxed Mac build may only write inside "
                    + "~/Library/Containers/com.silachev.bsides/Data; see AGENTS.md → Running the app."
            }
        }
        return nil
    }

    /// The folder for `directory`: inside `root` when the run is isolated, else the system's.
    static func folder(
        _ directory: FileManager.SearchPathDirectory, isolatedName: String, root: URL?
    ) throws -> URL {
        if let root {
            let url = root.appending(path: isolatedName, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            return url
        }
        return try FileManager.default.url(
            for: directory, in: .userDomainMask, appropriateFor: nil, create: true)
    }
}
