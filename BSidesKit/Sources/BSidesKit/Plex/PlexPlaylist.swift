import Foundation

/// One of the server's own playlists, plain or smart, as `/playlists?playlistType=audio` lists it
/// (#127; docs/research.md → Plex API → Playlists). B-Sides only reads them: it never creates,
/// edits or deletes a Plex playlist (AGENTS.md → Ground rules → read-only on the library).
public struct PlexPlaylist: Decodable, Hashable, Sendable, Identifiable {
    public let ratingKey: String
    public let title: String
    /// Whether Plex fills it from rules of its own; its items are then Plex's answer at the time
    /// they're asked for.
    public let isSmart: Bool
    /// `audio`, `video` or `photo`; the list asks for `audio` only.
    public let playlistType: String?
    /// How many items it holds.
    public let leafCount: Int?
    /// In milliseconds, as Plex sends it.
    public let duration: Int?
    /// The path of the cover Plex draws from its items' covers.
    public let composite: String?
    public let addedAt: Int?
    public let updatedAt: Int?

    public var id: String { ratingKey }

    /// For fakes and tests; the app gets playlists by decoding Plex's JSON.
    public init(
        ratingKey: String, title: String, isSmart: Bool = false, playlistType: String? = "audio",
        leafCount: Int? = nil, duration: Int? = nil, composite: String? = nil, addedAt: Int? = nil,
        updatedAt: Int? = nil
    ) {
        self.ratingKey = ratingKey
        self.title = title
        self.isSmart = isSmart
        self.playlistType = playlistType
        self.leafCount = leafCount
        self.duration = duration
        self.composite = composite
        self.addedAt = addedAt
        self.updatedAt = updatedAt
    }

    enum CodingKeys: String, CodingKey {
        case ratingKey, title, smart, playlistType, leafCount, duration, composite, addedAt, updatedAt
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        // Rating keys are strings in Plex's JSON, but python-plexapi casts them to numbers, so a
        // number is read too.
        if let key = try? values.decode(String.self, forKey: .ratingKey) {
            ratingKey = key
        } else {
            ratingKey = String(try values.decode(Int.self, forKey: .ratingKey))
        }
        title = try values.decode(String.self, forKey: .title)
        // `smart` is a boolean in JSON and "1" or "0" in XML; both read.
        if let flag = try? values.decodeIfPresent(Bool.self, forKey: .smart) {
            isSmart = flag
        } else if let number = try? values.decodeIfPresent(Int.self, forKey: .smart) {
            isSmart = number != 0
        } else {
            isSmart = (try? values.decodeIfPresent(String.self, forKey: .smart)) == "1"
        }
        playlistType = try values.decodeIfPresent(String.self, forKey: .playlistType)
        leafCount = try? values.decodeIfPresent(Int.self, forKey: .leafCount)
        duration = try? values.decodeIfPresent(Int.self, forKey: .duration)
        composite = try values.decodeIfPresent(String.self, forKey: .composite)
        addedAt = try? values.decodeIfPresent(Int.self, forKey: .addedAt)
        updatedAt = try? values.decodeIfPresent(Int.self, forKey: .updatedAt)
    }
}
