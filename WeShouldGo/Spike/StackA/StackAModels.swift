// Phase 0 spike — Stack A local models. SwiftData is the local source of truth
// (no automatic CloudKit mirroring); StackASync moves records to and from CloudKit.

import CloudKit
import Foundation
import SwiftData

/// Per-field last-modified times. Synced as JSON in each record's `fieldTimes` field
/// so a conflict can be merged field by field, last writer wins per field.
nonisolated enum FieldClock {
    static func decode(_ data: Data?) -> [String: Date] {
        guard let data, let times = try? JSONDecoder().decode([String: Date].self, from: data) else { return [:] }
        return times
    }

    static func encode(_ times: [String: Date]) -> Data? {
        try? JSONEncoder().encode(times)
    }
}

@Model
final class ATrip {
    @Attribute(.unique) var id: UUID
    var title: String
    var notes: String
    var createdAt: Date
    var modifiedAt: Date
    /// `trip-<uuid>` — one CloudKit zone per trip.
    var zoneName: String
    /// `CKCurrentUserDefaultName` when I own the zone; the owner's record name otherwise.
    var zoneOwnerName: String
    /// Last known server system fields (change tag), archived.
    var systemFields: Data?
    var fieldTimesData: Data?
    @Relationship(deleteRule: .cascade, inverse: \AItem.trip) var items: [AItem] = []

    init(id: UUID = UUID(), title: String, zoneOwnerName: String = CKCurrentUserDefaultName) {
        self.id = id
        self.title = title
        self.notes = ""
        self.createdAt = .now
        self.modifiedAt = .now
        self.zoneName = StackASync.tripZonePrefix + id.uuidString
        self.zoneOwnerName = zoneOwnerName
    }

    var isOwnedByMe: Bool { zoneOwnerName == CKCurrentUserDefaultName }
    var zoneID: CKRecordZone.ID { CKRecordZone.ID(zoneName: zoneName, ownerName: zoneOwnerName) }
    var recordID: CKRecord.ID { CKRecord.ID(recordName: id.uuidString, zoneID: zoneID) }
    var sortedItems: [AItem] { items.sorted { $0.createdAt < $1.createdAt } }

    var fieldTimes: [String: Date] {
        get { FieldClock.decode(fieldTimesData) }
        set { fieldTimesData = FieldClock.encode(newValue) }
    }
}

@Model
final class AItem {
    @Attribute(.unique) var id: UUID
    var title: String
    var createdAt: Date
    var modifiedAt: Date
    var systemFields: Data?
    var fieldTimesData: Data?
    var trip: ATrip?

    init(id: UUID = UUID(), title: String, createdAt: Date = .now) {
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.modifiedAt = createdAt
    }

    var recordID: CKRecord.ID? {
        trip.map { CKRecord.ID(recordName: id.uuidString, zoneID: $0.zoneID) }
    }

    var fieldTimes: [String: Date] {
        get { FieldClock.decode(fieldTimesData) }
        set { fieldTimesData = FieldClock.encode(newValue) }
    }
}
