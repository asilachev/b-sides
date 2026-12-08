import Foundation

/// One of a music section's radio stations, such as Library Radio (#107): Plex lists them in the
/// section's `music.stations` hub, and plays one through a play queue made from its `key`
/// (docs/research.md → Plex API → Stations).
public struct PlexStation: Decodable, Hashable, Sendable, Identifiable {
    /// The station's path on the server, such as `/library/sections/7/stations/1`.
    public let key: String
    public let title: String

    public var id: String { key }

    public init(key: String, title: String) {
        self.key = key
        self.title = title
    }
}

/// A section's hubs, `/hubs/sections/{id}?includeStations=1`: `{"MediaContainer":{"Hub":[…]}}`.
public struct PlexHubs: Decodable, Sendable {
    public let hubs: [Hub]

    public struct Hub: Decodable, Sendable {
        public let hubIdentifier: String?
        public let context: String?
        public let title: String?
        /// The hub's items; for the stations hub, its stations. Items without a key or a title
        /// are left out rather than failing the list.
        public let items: [PlexStation]

        enum CodingKeys: String, CodingKey {
            case hubIdentifier, context, title
            case items = "Metadata"
        }

        /// Plex names the stations hub `music.stations` (`hub.music.stations` in its context);
        /// python-plexapi looks for the context, another client for the identifier, so either
        /// will do.
        public var isStations: Bool {
            hubIdentifier == "music.stations" || context == "hub.music.stations"
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            hubIdentifier = try container.decodeIfPresent(String.self, forKey: .hubIdentifier)
            context = try container.decodeIfPresent(String.self, forKey: .context)
            title = try container.decodeIfPresent(String.self, forKey: .title)
            let loose = try container.decodeIfPresent([LooseStation].self, forKey: .items) ?? []
            items = loose.compactMap(\.station)
        }
    }

    enum CodingKeys: String, CodingKey {
        case hubs = "Hub"
    }

    public init(from decoder: any Decoder) throws {
        hubs = try decoder.container(keyedBy: CodingKeys.self).decodeIfPresent([Hub].self, forKey: .hubs) ?? []
    }

    /// The stations of the `music.stations` hub; none when the server lists no such hub.
    public var stations: [PlexStation] {
        hubs.first(where: \.isStations)?.items ?? []
    }

    /// An item that may lack what a station needs, such as an album in another hub.
    private struct LooseStation: Decodable {
        let key: String?
        let title: String?

        var station: PlexStation? {
            guard let key, !key.isEmpty, let title else { return nil }
            return PlexStation(key: key, title: title)
        }
    }
}

/// A play queue as `POST /playQueues` and `GET /playQueues/{id}` answer: its id, how many items
/// it holds in all, and the window of tracks sent.
struct PlexPlayQueue: Decodable, Sendable {
    let id: Int?
    let totalCount: Int?
    let tracks: [PlexTrack]

    enum CodingKeys: String, CodingKey {
        case id = "playQueueID"
        case totalCount = "playQueueTotalCount"
        case tracks = "Metadata"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(Int.self, forKey: .id)
        totalCount = try container.decodeIfPresent(Int.self, forKey: .totalCount)
        tracks = try container.decodeIfPresent([PlexTrack].self, forKey: .tracks) ?? []
    }
}
