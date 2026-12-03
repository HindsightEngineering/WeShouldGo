// Phase 0 spike — Stack A: SwiftData + CKSyncEngine.
// - One zone per trip in the owner's private database, shared with a zone-wide CKShare.
// - Two engines: private database (my trips) and shared database (trips shared with me).
// - Conflicts merge field by field using per-field timestamps (FieldClock).
// - Pending deletes live in the engine's serialized state until the server confirms
//   them, which serves as the local tombstone.

import CloudKit
import Foundation
import Observation
import SwiftData

@MainActor
@Observable
final class StackASync {
    static let shared = StackASync()
    nonisolated static let tripZonePrefix = "trip-"

    private enum RecordType {
        static let trip = "Trip"
        static let item = "Item"
    }

    @ObservationIgnored let modelContainer: ModelContainer
    @ObservationIgnored private let ckContainer = SpikeConfig.container
    @ObservationIgnored private var privateEngine: CKSyncEngine?
    @ObservationIgnored private var sharedEngine: CKSyncEngine?

    private(set) var log: [String] = []
    /// Participant permission per shared zone name (nil = not fetched yet).
    private(set) var permissions: [String: CKShare.ParticipantPermission] = [:]
    /// Owned zones that currently have a share.
    private(set) var sharedZoneNames: Set<String> = []

    private var context: ModelContext { modelContainer.mainContext }

    private init() {
        let folder = URL.applicationSupportDirectory.appending(path: "StackA", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let configuration = ModelConfiguration(url: folder.appending(path: "StackA.store"), cloudKitDatabase: .none)
        do {
            modelContainer = try ModelContainer(for: ATrip.self, AItem.self, configurations: configuration)
        } catch {
            fatalError("Stack A: could not create the model container: \(error)")
        }
    }

    func startIfNeeded() {
        guard privateEngine == nil else { return }
        privateEngine = CKSyncEngine(CKSyncEngine.Configuration(
            database: ckContainer.privateCloudDatabase,
            stateSerialization: loadState("private"),
            delegate: self
        ))
        sharedEngine = CKSyncEngine(CKSyncEngine.Configuration(
            database: ckContainer.sharedCloudDatabase,
            stateSerialization: loadState("shared"),
            delegate: self
        ))
        append("Sync engines started")
    }

    private func engine(for trip: ATrip) -> CKSyncEngine? {
        trip.isOwnedByMe ? privateEngine : sharedEngine
    }

    private func database(for trip: ATrip) -> CKDatabase {
        trip.isOwnedByMe ? ckContainer.privateCloudDatabase : ckContainer.sharedCloudDatabase
    }

    private func append(_ message: String) {
        log.insert(SpikeLog.line(message), at: 0)
        if log.count > 60 { log.removeLast() }
    }

    private func saveContext() {
        do {
            try context.save()
        } catch {
            append("Local save FAILED: \(error.localizedDescription)")
        }
    }

    // MARK: Engine state persistence

    private func stateURL(_ name: String) -> URL {
        URL.applicationSupportDirectory.appending(path: "StackA/\(name).syncstate")
    }

    private func loadState(_ name: String) -> CKSyncEngine.State.Serialization? {
        guard let data = try? Data(contentsOf: stateURL(name)) else { return nil }
        return try? JSONDecoder().decode(CKSyncEngine.State.Serialization.self, from: data)
    }

    private func saveState(_ state: CKSyncEngine.State.Serialization, for engine: CKSyncEngine) {
        let name = engine === sharedEngine ? "shared" : "private"
        do {
            try JSONEncoder().encode(state).write(to: stateURL(name), options: .atomic)
        } catch {
            append("Saving \(name) engine state FAILED: \(error.localizedDescription)")
        }
    }

    // MARK: Local writes (the repository layer in production)

    func createTrip() {
        startIfNeeded()
        let now = Date.now
        let trip = ATrip(title: "Trip \(now.formatted(date: .omitted, time: .shortened))")
        trip.fieldTimes = ["title": now, "notes": now]
        context.insert(trip)

        var recordIDs = [trip.recordID]
        for (index, name) in ["Flight SAN → OGG", "Hotel", "Beach day"].enumerated() {
            let item = AItem(title: name, createdAt: now.addingTimeInterval(Double(index)))
            item.fieldTimes = ["title": now]
            item.trip = trip
            context.insert(item)
            if let id = item.recordID { recordIDs.append(id) }
        }
        saveContext()

        privateEngine?.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: trip.zoneID))])
        privateEngine?.state.add(pendingRecordZoneChanges: recordIDs.map { .saveRecord($0) })
        append("Created \(trip.title)")
    }

    /// Writes only changed fields, stamps each with the current time, and bumps the trip's
    /// modifiedAt (spec §3: child edits must bump Trip.modifiedAt).
    func apply(_ draft: SpikeTripSnapshot, to trip: ATrip) {
        let now = Date.now
        var changed: [CKRecord.ID] = []
        var times = trip.fieldTimes
        var tripChanged = false
        if draft.title != trip.title {
            trip.title = draft.title
            times["title"] = now
            tripChanged = true
        }
        if draft.notes != trip.notes {
            trip.notes = draft.notes
            times["notes"] = now
            tripChanged = true
        }
        if tripChanged {
            trip.fieldTimes = times
        }
        for itemDraft in draft.items {
            guard let item = trip.items.first(where: { $0.id == itemDraft.id }), item.title != itemDraft.title else { continue }
            item.title = itemDraft.title
            item.fieldTimes["title"] = now
            item.modifiedAt = now
            if let id = item.recordID { changed.append(id) }
        }
        guard tripChanged || !changed.isEmpty else { return }
        trip.modifiedAt = now
        changed.append(trip.recordID)
        saveContext()
        engine(for: trip)?.state.add(pendingRecordZoneChanges: changed.map { .saveRecord($0) })
    }

    func addItem(to trip: ATrip) {
        let now = Date.now
        let item = AItem(title: "New item", createdAt: now)
        item.fieldTimes = ["title": now]
        item.trip = trip
        context.insert(item)
        trip.modifiedAt = now
        saveContext()
        let ids = [item.recordID, trip.recordID].compactMap { $0 }
        engine(for: trip)?.state.add(pendingRecordZoneChanges: ids.map { .saveRecord($0) })
    }

    func deleteItem(_ id: UUID, from trip: ATrip) {
        guard let item = trip.items.first(where: { $0.id == id }), let recordID = item.recordID else { return }
        trip.modifiedAt = .now
        context.delete(item)
        saveContext()
        engine(for: trip)?.state.add(pendingRecordZoneChanges: [.deleteRecord(recordID), .saveRecord(trip.recordID)])
    }

    /// Owner only: deleting the zone deletes the trip for every participant.
    func deleteTrip(_ trip: ATrip) {
        guard trip.isOwnedByMe else { return }
        privateEngine?.state.add(pendingDatabaseChanges: [.deleteZone(trip.zoneID)])
        context.delete(trip)
        saveContext()
    }

    func syncNow() async {
        startIfNeeded()
        for engine in [privateEngine, sharedEngine].compactMap({ $0 }) {
            do {
                try await engine.fetchChanges()
                try await engine.sendChanges()
            } catch {
                append("Sync now FAILED: \(error.localizedDescription)")
            }
        }
        append("Sync now finished")
    }

    // MARK: Sharing

    private func shareRecordID(for trip: ATrip) -> CKRecord.ID {
        CKRecord.ID(recordName: CKRecordNameZoneWideShare, zoneID: trip.zoneID)
    }

    private func fetchShare(for trip: ATrip) async -> CKShare? {
        do {
            return try await database(for: trip).record(for: shareRecordID(for: trip)) as? CKShare
        } catch {
            return nil
        }
    }

    func refreshShareState(for trip: ATrip) async {
        let share = await fetchShare(for: trip)
        if trip.isOwnedByMe {
            if share == nil {
                sharedZoneNames.remove(trip.zoneName)
            } else {
                sharedZoneNames.insert(trip.zoneName)
            }
        } else {
            permissions[trip.zoneName] = share?.currentUserParticipant?.permission
        }
    }

    func isShared(_ trip: ATrip) -> Bool {
        trip.isOwnedByMe ? sharedZoneNames.contains(trip.zoneName) : true
    }

    func canEdit(_ trip: ATrip) -> Bool {
        trip.isOwnedByMe || permissions[trip.zoneName] == .readWrite
    }

    /// Returns the zone-wide share for an owned trip, creating it if needed.
    func share(for trip: ATrip) async throws -> CKShare {
        if let existing = await fetchShare(for: trip) { return existing }
        // The zone and its records must reach the server before the zone can be shared.
        try await privateEngine?.sendChanges()

        let share = CKShare(recordZoneID: trip.zoneID)
        share[CKShare.SystemFieldKey.title] = trip.title
        let result = try await ckContainer.privateCloudDatabase.modifyRecords(saving: [share], deleting: [])
        if let saveResult = result.saveResults[share.recordID] {
            _ = try saveResult.get()
        }
        sharedZoneNames.insert(trip.zoneName)
        append("Created zone-wide share for \(trip.title)")
        return share
    }

    func sharingDidStop(for trip: ATrip) {
        sharedZoneNames.remove(trip.zoneName)
        append("Stopped sharing \(trip.title)")
    }

    /// Owner only: deleting the share removes every participant's access.
    func stopSharing(_ trip: ATrip) async {
        do {
            _ = try await ckContainer.privateCloudDatabase.modifyRecords(saving: [], deleting: [shareRecordID(for: trip)])
            sharingDidStop(for: trip)
        } catch {
            append("Stop sharing FAILED: \(error.localizedDescription)")
        }
    }

    /// Participant only: deleting the share from my shared database leaves it.
    func leave(_ trip: ATrip) async {
        do {
            _ = try await ckContainer.sharedCloudDatabase.modifyRecords(saving: [], deleting: [shareRecordID(for: trip)])
            let zoneID = trip.zoneID
            removeLocalZone(zoneID)
            saveContext()
            append("Left shared trip")
        } catch {
            append("Leave FAILED: \(error.localizedDescription)")
        }
    }

    func accept(_ metadata: CKShare.Metadata) async {
        startIfNeeded()
        do {
            _ = try await ckContainer.accept(metadata)
            append("Accepted share: \(metadata.share[CKShare.SystemFieldKey.title] as? String ?? "trip")")
            try await sharedEngine?.fetchChanges()
        } catch {
            append("Accept FAILED: \(error.localizedDescription)")
        }
    }

    // MARK: Record mapping (RecordMapper in production)

    private static func decodeSystemFields(_ data: Data?) -> CKRecord? {
        guard let data, let coder = try? NSKeyedUnarchiver(forReadingFrom: data) else { return nil }
        coder.requiresSecureCoding = true
        defer { coder.finishDecoding() }
        return CKRecord(coder: coder)
    }

    private static func encodeSystemFields(_ record: CKRecord) -> Data {
        let coder = NSKeyedArchiver(requiringSecureCoding: true)
        record.encodeSystemFields(with: coder)
        coder.finishEncoding()
        return coder.encodedData
    }

    private func record(for trip: ATrip) -> CKRecord {
        let record = Self.decodeSystemFields(trip.systemFields)
            ?? CKRecord(recordType: RecordType.trip, recordID: trip.recordID)
        record["title"] = trip.title
        record["notes"] = trip.notes
        record["createdAt"] = trip.createdAt
        record["modifiedAt"] = trip.modifiedAt
        record["fieldTimes"] = trip.fieldTimesData
        return record
    }

    private func record(for item: AItem) -> CKRecord? {
        guard let trip = item.trip, let recordID = item.recordID else { return nil }
        let record = Self.decodeSystemFields(item.systemFields)
            ?? CKRecord(recordType: RecordType.item, recordID: recordID)
        record["title"] = item.title
        record["createdAt"] = item.createdAt
        record["modifiedAt"] = item.modifiedAt
        record["fieldTimes"] = item.fieldTimesData
        record["trip"] = CKRecord.Reference(recordID: trip.recordID, action: .deleteSelf)
        return record
    }

    private func fetchTrip(_ id: UUID) -> ATrip? {
        var descriptor = FetchDescriptor<ATrip>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    private func fetchItem(_ id: UUID) -> AItem? {
        var descriptor = FetchDescriptor<AItem>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    fileprivate func recordToSend(_ recordID: CKRecord.ID) -> CKRecord? {
        guard let id = UUID(uuidString: recordID.recordName) else { return nil }
        if let trip = fetchTrip(id) { return record(for: trip) }
        if let item = fetchItem(id) { return record(for: item) }
        // Gone locally: returning nil drops the pending change.
        return nil
    }

    /// Merges a server record into the local store, field by field.
    /// Returns true when some local field is newer, meaning the local copy must be re-sent.
    @discardableResult
    private func merge(_ record: CKRecord) -> Bool {
        guard let id = UUID(uuidString: record.recordID.recordName) else { return false }
        let serverTimes = FieldClock.decode(record["fieldTimes"] as? Data)
        let zoneID = record.recordID.zoneID

        switch record.recordType {
        case RecordType.trip:
            let trip = fetchTrip(id) ?? insertPlaceholderTrip(id, zoneID: zoneID)
            trip.systemFields = Self.encodeSystemFields(record)
            var times = trip.fieldTimes
            // Evaluate both merges (no short-circuit) so every field is merged.
            let titleWins = mergeField("title", \ATrip.title, into: trip, times: &times, record: record, serverTimes: serverTimes)
            let notesWins = mergeField("notes", \ATrip.notes, into: trip, times: &times, record: record, serverTimes: serverTimes)
            let localWins = titleWins || notesWins
            trip.fieldTimes = times
            trip.createdAt = record["createdAt"] as? Date ?? trip.createdAt
            trip.modifiedAt = max(trip.modifiedAt, record["modifiedAt"] as? Date ?? .distantPast)
            return localWins

        case RecordType.item:
            guard
                let reference = record["trip"] as? CKRecord.Reference,
                let tripID = UUID(uuidString: reference.recordID.recordName)
            else { return false }
            let trip = fetchTrip(tripID) ?? insertPlaceholderTrip(tripID, zoneID: zoneID)
            let item = fetchItem(id) ?? {
                let item = AItem(id: id, title: "", createdAt: record["createdAt"] as? Date ?? .now)
                context.insert(item)
                return item
            }()
            item.trip = trip
            item.systemFields = Self.encodeSystemFields(record)
            var times = item.fieldTimes
            let localWins = mergeField("title", \AItem.title, into: item, times: &times, record: record, serverTimes: serverTimes)
            item.fieldTimes = times
            item.modifiedAt = max(item.modifiedAt, record["modifiedAt"] as? Date ?? .distantPast)
            return localWins

        default:
            // e.g. the cloudkit.share record itself.
            return false
        }
    }

    /// Takes the server's value unless the local field was changed more recently.
    private func mergeField<Model>(
        _ key: String,
        _ keyPath: ReferenceWritableKeyPath<Model, String>,
        into model: Model,
        times: inout [String: Date],
        record: CKRecord,
        serverTimes: [String: Date]
    ) -> Bool {
        let serverTime = serverTimes[key] ?? .distantPast
        let localTime = times[key] ?? .distantPast
        if serverTime >= localTime {
            model[keyPath: keyPath] = record[key] as? String ?? ""
            times[key] = serverTimes[key]
            return false
        }
        return true
    }

    /// A child can arrive before its trip; create an empty trip the trip record will fill in.
    private func insertPlaceholderTrip(_ id: UUID, zoneID: CKRecordZone.ID) -> ATrip {
        let trip = ATrip(id: id, title: "", zoneOwnerName: zoneID.ownerName)
        trip.zoneName = zoneID.zoneName
        trip.createdAt = .distantPast
        trip.modifiedAt = .distantPast
        context.insert(trip)
        return trip
    }

    private func deleteLocal(recordName: String) {
        guard let id = UUID(uuidString: recordName) else { return }
        if let trip = fetchTrip(id) {
            context.delete(trip)
        } else if let item = fetchItem(id) {
            item.trip?.modifiedAt = .now
            context.delete(item)
        }
    }

    private func removeLocalZone(_ zoneID: CKRecordZone.ID) {
        let zoneName = zoneID.zoneName
        let descriptor = FetchDescriptor<ATrip>(predicate: #Predicate { $0.zoneName == zoneName })
        for trip in (try? context.fetch(descriptor)) ?? [] {
            context.delete(trip)
        }
        permissions[zoneName] = nil
        sharedZoneNames.remove(zoneName)
    }

    private func storeSystemFields(_ record: CKRecord) {
        guard let id = UUID(uuidString: record.recordID.recordName) else { return }
        let data = Self.encodeSystemFields(record)
        if let trip = fetchTrip(id) {
            trip.systemFields = data
        } else if let item = fetchItem(id) {
            item.systemFields = data
        }
    }

    private func clearSystemFields(_ recordID: CKRecord.ID) {
        guard let id = UUID(uuidString: recordID.recordName) else { return }
        fetchTrip(id)?.systemFields = nil
        fetchItem(id)?.systemFields = nil
    }

    // MARK: Engine events

    fileprivate func handle(_ event: CKSyncEngine.Event, from engine: CKSyncEngine) {
        let isShared = engine === sharedEngine
        let scope = isShared ? "shared" : "private"

        switch event {
        case .stateUpdate(let update):
            saveState(update.stateSerialization, for: engine)

        case .accountChange(let change):
            append("[\(scope)] account change: \(change.changeType)")

        case .fetchedDatabaseChanges(let changes):
            for deletion in changes.deletions where deletion.zoneID.zoneName.hasPrefix(Self.tripZonePrefix) {
                removeLocalZone(deletion.zoneID)
                append("[\(scope)] zone removed: \(deletion.zoneID.zoneName.prefix(13))…")
            }
            saveContext()

        case .fetchedRecordZoneChanges(let changes):
            for modification in changes.modifications {
                if merge(modification.record) {
                    engine.state.add(pendingRecordZoneChanges: [.saveRecord(modification.record.recordID)])
                }
            }
            for deletion in changes.deletions {
                deleteLocal(recordName: deletion.recordID.recordName)
            }
            if !changes.modifications.isEmpty || !changes.deletions.isEmpty {
                append("[\(scope)] fetched \(changes.modifications.count) changed, \(changes.deletions.count) deleted")
            }
            saveContext()

        case .sentRecordZoneChanges(let sent):
            for record in sent.savedRecords {
                storeSystemFields(record)
            }
            for failure in sent.failedRecordSaves {
                handleFailedSave(failure, engine: engine, scope: scope)
            }
            if !sent.savedRecords.isEmpty || !sent.deletedRecordIDs.isEmpty {
                append("[\(scope)] sent \(sent.savedRecords.count) saved, \(sent.deletedRecordIDs.count) deleted")
            }
            saveContext()

        case .sentDatabaseChanges(let sent):
            for failure in sent.failedZoneSaves {
                append("[\(scope)] zone save FAILED: \(failure.error.localizedDescription)")
            }

        default:
            break
        }
    }

    private func handleFailedSave(
        _ failure: CKSyncEngine.Event.SentRecordZoneChanges.FailedRecordSave,
        engine: CKSyncEngine,
        scope: String
    ) {
        let recordID = failure.record.recordID
        switch failure.error.code {
        case .serverRecordChanged:
            // Merge the server copy field by field, adopt its change tag, and re-send.
            if let serverRecord = failure.error.serverRecord {
                merge(serverRecord)
                append("[\(scope)] conflict merged field by field")
            }
            engine.state.add(pendingRecordZoneChanges: [.saveRecord(recordID)])

        case .zoneNotFound where engine === privateEngine:
            engine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: recordID.zoneID))])
            clearSystemFields(recordID)
            engine.state.add(pendingRecordZoneChanges: [.saveRecord(recordID)])

        case .unknownItem:
            clearSystemFields(recordID)
            engine.state.add(pendingRecordZoneChanges: [.saveRecord(recordID)])

        case .networkFailure, .networkUnavailable, .zoneBusy, .serviceUnavailable,
             .notAuthenticated, .operationCancelled, .requestRateLimited:
            // CKSyncEngine retries these on its own.
            break

        default:
            append("[\(scope)] save FAILED (\(failure.error.code.rawValue)): \(failure.error.localizedDescription)")
        }
    }

    fileprivate func nextBatch(
        _ context: CKSyncEngine.SendChangesContext,
        from engine: CKSyncEngine
    ) async -> CKSyncEngine.RecordZoneChangeBatch? {
        let scope = context.options.scope
        let pending = engine.state.pendingRecordZoneChanges.filter { scope.contains($0) }
        guard !pending.isEmpty else { return nil }
        return await CKSyncEngine.RecordZoneChangeBatch(pendingChanges: pending) { recordID in
            await self.recordToSend(recordID)
        }
    }
}

extension StackASync: CKSyncEngineDelegate {
    nonisolated func handleEvent(_ event: CKSyncEngine.Event, syncEngine: CKSyncEngine) async {
        await handle(event, from: syncEngine)
    }

    nonisolated func nextRecordZoneChangeBatch(
        _ context: CKSyncEngine.SendChangesContext,
        syncEngine: CKSyncEngine
    ) async -> CKSyncEngine.RecordZoneChangeBatch? {
        await nextBatch(context, from: syncEngine)
    }
}
