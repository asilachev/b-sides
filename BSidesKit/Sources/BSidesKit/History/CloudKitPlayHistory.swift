import CloudKit
import Foundation

/// The listening history in the user's private iCloud database (#130): one `Play` record per
/// play, named by the play's id, in a zone of its own, so a fetch asks only for what changed since
/// the last one. Only the user's own iCloud account can read it; the developer can't
/// (docs/decisions.md → 2026-12-08 · Listening history in the user's iCloud).
///
/// It needs the iCloud entitlement for `containerIdentifier`, which a build gets only once the
/// container exists in the developer portal and the target is signed with the team (README →
/// iCloud). Creating a `CKContainer` without the entitlement crashes, so the app makes one only
/// when its Info.plist names the container (`fromBundle()`); otherwise the history stays local.
public actor CloudKitPlayHistory: PlayHistoryCloud {
    /// The container the owner creates in the developer portal.
    public static let containerIdentifier = "iCloud.com.silachev.bsides"
    /// The Info.plist key that turns sync on, filled from the `BSIDES_ICLOUD_CONTAINER` build setting.
    public static let infoKey = "BSidesICloudContainer"

    static let recordType = "Play"
    static let zoneID = CKRecordZone.ID(zoneName: "History", ownerName: CKCurrentUserDefaultName)

    private let container: CKContainer
    private var zoneReady = false

    public init(containerIdentifier: String) {
        container = CKContainer(identifier: containerIdentifier)
    }

    /// The cloud the build's Info.plist names, or `nil` when it names none, as in every build
    /// before the owner turns iCloud on.
    public static func fromBundle(_ bundle: Bundle = .main) -> CloudKitPlayHistory? {
        guard let identifier = bundle.object(forInfoDictionaryKey: infoKey) as? String,
            identifier.hasPrefix("iCloud.")
        else { return nil }
        return CloudKitPlayHistory(containerIdentifier: identifier)
    }

    private var database: CKDatabase { container.privateCloudDatabase }

    public func isAvailable() async -> Bool {
        (try? await container.accountStatus()) == .available
    }

    public func push(_ plays: [PlayRecord]) async throws {
        try await prepareZone()
        let records = plays.map(Self.record)
        let (saved, _) = try await database.modifyRecords(
            saving: records, deleting: [], savePolicy: .allKeys, atomically: false)
        for (_, result) in saved {
            if case .failure(let error) = result { throw error }
        }
    }

    public func fetch(since token: Data?) async throws -> PlayHistoryChanges {
        try await prepareZone()
        let since = token.flatMap {
            try? NSKeyedUnarchiver.unarchivedObject(ofClass: CKServerChangeToken.self, from: $0)
        }
        let changes = try await database.recordZoneChanges(inZoneWith: Self.zoneID, since: since)
        let plays = changes.modificationResultsByID.values.compactMap { result in
            (try? result.get()).flatMap { Self.play(from: $0.record) }
        }
        let next = try? NSKeyedArchiver.archivedData(
            withRootObject: changes.changeToken, requiringSecureCoding: true)
        return PlayHistoryChanges(plays: plays, token: next, moreComing: changes.moreComing)
    }

    private func prepareZone() async throws {
        guard !zoneReady else { return }
        _ = try await database.modifyRecordZones(saving: [CKRecordZone(zoneID: Self.zoneID)], deleting: [])
        zoneReady = true
    }

    // MARK: Records

    /// A play as a record. Field names are the record type's schema in iCloud: never rename one,
    /// only add (AGENTS.md → Code → Saved data is a promise).
    static func record(_ play: PlayRecord) -> CKRecord {
        let record = CKRecord(
            recordType: recordType, recordID: CKRecord.ID(recordName: play.id.uuidString, zoneID: zoneID))
        record["trackKey"] = play.trackKey
        record["title"] = play.title
        record["artist"] = play.artist
        record["album"] = play.album
        record["albumKey"] = play.albumKey
        record["genre"] = play.genre
        record["library"] = play.library
        record["startedAt"] = play.startedAt
        record["listened"] = play.listened
        record["duration"] = play.duration
        record["finished"] = play.finished ? 1 : 0
        return record
    }

    /// The play a record holds, or `nil` for one missing what every play has.
    static func play(from record: CKRecord) -> PlayRecord? {
        guard record.recordType == recordType, let id = UUID(uuidString: record.recordID.recordName),
            let trackKey = record["trackKey"] as? String, let startedAt = record["startedAt"] as? Date
        else { return nil }
        return PlayRecord(
            id: id, trackKey: trackKey, title: record["title"] as? String ?? "",
            artist: record["artist"] as? String ?? "", album: record["album"] as? String ?? "",
            albumKey: record["albumKey"] as? String, genre: record["genre"] as? String,
            library: record["library"] as? String ?? "", startedAt: startedAt,
            listened: record["listened"] as? Double ?? 0, duration: record["duration"] as? Double,
            finished: (record["finished"] as? Int64 ?? 0) != 0)
    }
}
