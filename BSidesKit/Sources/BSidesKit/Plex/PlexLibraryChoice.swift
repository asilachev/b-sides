import Foundation

/// The server and the music sections the user picked, kept across launches (#6). Several sections
/// merge into one shelf.
///
/// Only ids and names: the server's token comes from plex.tv's resources list on each launch, and
/// any token B-Sides keeps lives in the Keychain, never next to this (AGENTS.md → Ground rules).
public struct PlexLibraryChoice: Codable, Hashable, Sendable {
    /// One picked music section.
    public struct Section: Codable, Hashable, Sendable {
        /// The section's `key`, as in `/library/sections/{key}`.
        public var key: String
        /// Its title when picked, to show before the server answers.
        public var title: String

        public init(key: String, title: String) {
            self.key = key
            self.title = title
        }

        public init(_ section: PlexSection) {
            self.init(key: section.key, title: section.title)
        }
    }

    /// The server's machine identifier (`PlexServer.clientIdentifier`).
    public var serverID: String
    /// The server's name when picked, so an offline server can still be named
    /// (`PlexServerStatus.message(serverName:)`).
    public var serverName: String
    /// At least one section.
    public var sections: [Section]

    public init(serverID: String, serverName: String, sections: [Section]) {
        self.serverID = serverID
        self.serverName = serverName
        self.sections = sections
    }

    public init(server: PlexServer, sections: [PlexSection]) {
        self.init(
            serverID: server.clientIdentifier, serverName: server.name,
            sections: sections.map(Section.init))
    }

    /// The chosen server in a fresh list from plex.tv, or `nil` when it's no longer there, such as
    /// when its owner stopped sharing it.
    public func server(in servers: [PlexServer]) -> PlexServer? {
        servers.first { $0.clientIdentifier == serverID }
    }

    enum CodingKeys: String, CodingKey {
        case serverID, serverName, sections
    }

    /// Saved choices keep loading after every update (AGENTS.md → Code → Saved data is a
    /// promise), so anything added later must be optional here.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        serverID = try container.decode(String.self, forKey: .serverID)
        serverName = try container.decodeIfPresent(String.self, forKey: .serverName) ?? ""
        sections = try container.decodeIfPresent([Section].self, forKey: .sections) ?? []
    }
}

/// Where the user's `PlexLibraryChoice` is kept.
public protocol LibraryChoiceStore: Sendable {
    /// The saved choice, or `nil` before the user picked one.
    func choice() throws -> PlexLibraryChoice?
    func setChoice(_ choice: PlexLibraryChoice) throws
    /// Forgets the choice, such as on sign-out. Does nothing when there is none.
    func removeChoice() throws
}

/// The choice as JSON in `UserDefaults`: it holds no secret, only ids and names.
public struct UserDefaultsLibraryChoiceStore: LibraryChoiceStore, @unchecked Sendable {
    // @unchecked: `UserDefaults` is thread-safe (Apple's docs), but not marked `Sendable`.
    public static let key = "plex.libraryChoice"
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = StorageLocation.defaults) {
        self.defaults = defaults
    }

    public func choice() throws -> PlexLibraryChoice? {
        guard let data = defaults.data(forKey: Self.key) else { return nil }
        return try JSONDecoder().decode(PlexLibraryChoice.self, from: data)
    }

    public func setChoice(_ choice: PlexLibraryChoice) throws {
        defaults.set(try JSONEncoder().encode(choice), forKey: Self.key)
    }

    public func removeChoice() {
        defaults.removeObject(forKey: Self.key)
    }
}

/// The choice in memory, for tests and previews.
public final class InMemoryLibraryChoiceStore: LibraryChoiceStore, @unchecked Sendable {
    // @unchecked: every access to `stored` goes through `lock`.
    private let lock = NSLock()
    private var stored: PlexLibraryChoice?

    public init(choice: PlexLibraryChoice? = nil) {
        stored = choice
    }

    public func choice() -> PlexLibraryChoice? { lock.withLock { stored } }
    public func setChoice(_ choice: PlexLibraryChoice) { lock.withLock { stored = choice } }
    public func removeChoice() { lock.withLock { stored = nil } }
}
