import Foundation

/// An album's tracks for the Mac inspector, and whether they came from the cache because the
/// server couldn't be reached (#69).
public struct AlbumTracks: Equatable, Sendable {
    public var tracks: [Track]
    /// The server couldn't be reached, so these are the library cache's, perhaps from before the
    /// album last changed on the server.
    public var isOffline: Bool

    public init(tracks: [Track], isOffline: Bool) {
        self.tracks = tracks
        self.isOffline = isOffline
    }
}

/// Where the app stands between launch and the shelf (#55): signed out, signing in, choosing a
/// server and its music libraries, loading, the shelf, or a problem.
public enum ConnectPhase: Hashable, Sendable {
    /// Reading the Keychain, the saved choice and the cache at launch.
    case starting
    case signedOut
    /// Waiting for plex.tv: `authURL` is the sign-in page to show, `nil` while the PIN is made.
    case signingIn(authURL: URL?)
    /// The user's servers, `nil` while plex.tv is asked for them.
    case choosingServer(servers: [PlexServer]?)
    /// The server's music libraries, `nil` while the server is asked for them.
    case choosingLibrary(server: PlexServer, sections: [PlexSection]?)
    case loading(LoadingProgress)
    case ready(LoadedLibrary)
    case failed(ConnectProblem)
}

/// What launch does, from what the device kept (#55: "relaunching opens the shelf straight from
/// the cache").
public enum LaunchRoute: Hashable, Sendable {
    /// Nobody is signed in.
    case signIn
    /// Signed in, but no library is chosen yet: the sign-in finished and the app closed before
    /// the user picked one.
    case chooseServer
    /// Signed in with a library chosen: open it, from the cache when there is one.
    case open(PlexLibraryChoice)

    public init(hasToken: Bool, choice: PlexLibraryChoice?) {
        guard hasToken else {
            self = .signIn
            return
        }
        if let choice, !choice.sections.isEmpty {
            self = .open(choice)
        } else {
            self = .chooseServer
        }
    }
}

/// How far loading a library has got, for the loading screen.
public struct LoadingProgress: Hashable, Sendable {
    /// The music library being loaded, when it has a name.
    public var sectionTitle: String?
    /// Which of the chosen libraries this is, from 0.
    public var sectionIndex: Int
    public var sectionCount: Int
    /// `LibrarySync`'s progress within the library; `nil` before its first page.
    public var progress: LibraryProgress?

    public init(
        sectionTitle: String? = nil, sectionIndex: Int = 0, sectionCount: Int = 1,
        progress: LibraryProgress? = nil
    ) {
        self.sectionTitle = sectionTitle
        self.sectionIndex = sectionIndex
        self.sectionCount = sectionCount
        self.progress = progress
    }

    /// The line under the progress bar, such as "Loading albums… 120 of 400".
    public var message: String {
        guard let progress else {
            return sectionTitle.map { "Opening \($0)…" } ?? "Opening the library…"
        }
        let what =
            switch progress.phase {
            case .artists: "artists"
            case .albums: "albums"
            case .sweep: "changes"
            }
        let verb = progress.phase == .sweep ? "Checking" : "Loading"
        guard let total = progress.total, progress.phase != .sweep else {
            return "\(verb) \(what)…"
        }
        return "\(verb) \(what)… \(progress.loaded) of \(total)"
    }

    /// 0…1 across every chosen library, when the current one's total is known; artists count as
    /// the first tenth of a library, albums as the rest.
    public var fraction: Double? {
        guard let progress, let within = progress.fraction, sectionCount > 0 else { return nil }
        let inSection =
            switch progress.phase {
            case .artists: 0.1 * within
            case .albums: 0.1 + 0.9 * within
            case .sweep: within
            }
        return (Double(sectionIndex) + inSection) / Double(sectionCount)
    }
}

/// A library loaded into the cache, ready for the shelf.
public struct LoadedLibrary: Hashable, Sendable {
    /// The shelf's title: the library's name, or the names of the merged libraries.
    public var title: String
    /// The server's name; `nil` for the demo.
    public var serverName: String?
    /// Every album of the chosen libraries, A–Z by artist.
    public var albums: [Album]
    /// The made-up demo library, with no account (#55: "Try the demo").
    public var isDemo: Bool
    /// The cached artists by rating key, for an artist's photo and tags (#126).
    public var artists: [String: Artist]

    public init(
        title: String, serverName: String?, albums: [Album], isDemo: Bool,
        artists: [String: Artist] = [:]
    ) {
        self.title = title
        self.serverName = serverName
        self.albums = albums
        self.isDemo = isDemo
        self.artists = artists
    }

    /// The albums of several caches as one shelf. An album in two libraries (same rating key)
    /// shows once.
    static func merging(
        _ snapshots: [LibrarySnapshot], title: String, serverName: String?, isDemo: Bool
    ) -> LoadedLibrary {
        var albums: [String: Album] = [:]
        var artists: [String: Artist] = [:]
        for snapshot in snapshots {
            albums.merge(snapshot.albums) { first, _ in first }
            artists.merge(snapshot.artists) { first, _ in first }
        }
        return LoadedLibrary(
            title: title, serverName: serverName,
            albums: AlbumOrder.artist.sorted(albums.values, artists: artists), isDemo: isDemo,
            artists: artists)
    }
}

extension PlexLibraryChoice {
    /// The shelf's title: the library's name, or the names joined, "Records & Tapes".
    public var title: String {
        let names = sections.map(\.title).filter { !$0.isEmpty }
        switch names.count {
        case 0: return serverName
        case 1: return names[0]
        default:
            return names.dropLast().joined(separator: ", ") + " & " + names[names.count - 1]
        }
    }
}
