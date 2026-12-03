// Phase 0 spike — Stack B: Core Data + NSPersistentCloudKitContainer.
// Two stores: private (my trips) and shared (trips others shared with me).
// Sharing moves a trip's object graph into its own share zone (handled by Core Data).

import CloudKit
import CoreData
import Observation

// MARK: - Managed objects

@objc(SpikeTrip)
nonisolated final class SpikeTrip: NSManagedObject {
    @NSManaged var uuid: UUID?
    @NSManaged var title: String?
    @NSManaged var notes: String?
    @NSManaged var createdAt: Date?
    @NSManaged var modifiedAt: Date?
    @NSManaged var items: NSSet?

    var sortedItems: [SpikeItem] {
        ((items as? Set<SpikeItem>) ?? [])
            .sorted { ($0.createdAt ?? .distantPast) < ($1.createdAt ?? .distantPast) }
    }
}

@objc(SpikeItem)
nonisolated final class SpikeItem: NSManagedObject {
    @NSManaged var uuid: UUID?
    @NSManaged var title: String?
    @NSManaged var createdAt: Date?
    @NSManaged var modifiedAt: Date?
    @NSManaged var trip: SpikeTrip?
}

/// Model built in code so the spike needs no .xcdatamodeld.
/// CloudKit rules: every attribute optional, every relationship optional with an inverse.
private enum StackBModel {
    static func make() -> NSManagedObjectModel {
        let trip = NSEntityDescription()
        trip.name = "SpikeTrip"
        trip.managedObjectClassName = "SpikeTrip"

        let item = NSEntityDescription()
        item.name = "SpikeItem"
        item.managedObjectClassName = "SpikeItem"

        trip.properties = [
            attribute("uuid", .UUIDAttributeType),
            attribute("title", .stringAttributeType),
            attribute("notes", .stringAttributeType),
            attribute("createdAt", .dateAttributeType),
            attribute("modifiedAt", .dateAttributeType),
        ]
        item.properties = [
            attribute("uuid", .UUIDAttributeType),
            attribute("title", .stringAttributeType),
            attribute("createdAt", .dateAttributeType),
            attribute("modifiedAt", .dateAttributeType),
        ]

        let tripItems = NSRelationshipDescription()
        tripItems.name = "items"
        tripItems.destinationEntity = item
        tripItems.minCount = 0
        tripItems.maxCount = 0 // to-many
        tripItems.isOptional = true
        tripItems.deleteRule = .cascadeDeleteRule

        let itemTrip = NSRelationshipDescription()
        itemTrip.name = "trip"
        itemTrip.destinationEntity = trip
        itemTrip.minCount = 0
        itemTrip.maxCount = 1
        itemTrip.isOptional = true
        itemTrip.deleteRule = .nullifyDeleteRule

        tripItems.inverseRelationship = itemTrip
        itemTrip.inverseRelationship = tripItems
        trip.properties.append(tripItems)
        item.properties.append(itemTrip)

        let model = NSManagedObjectModel()
        model.entities = [trip, item]
        return model
    }

    private static func attribute(_ name: String, _ type: NSAttributeType) -> NSAttributeDescription {
        let attribute = NSAttributeDescription()
        attribute.name = name
        attribute.attributeType = type
        attribute.isOptional = true
        return attribute
    }
}

// MARK: - Store

@MainActor
@Observable
final class StackBStore {
    static let shared = StackBStore()

    @ObservationIgnored let container: NSPersistentCloudKitContainer
    @ObservationIgnored private(set) var privateStore: NSPersistentStore?
    @ObservationIgnored private(set) var sharedStore: NSPersistentStore?
    @ObservationIgnored private var eventObserver: (any NSObjectProtocol)?
    private(set) var log: [String] = []
    /// Bumped whenever share state may have changed, so views re-read it.
    private(set) var shareRevision = 0

    var viewContext: NSManagedObjectContext { container.viewContext }

    private init() {
        container = NSPersistentCloudKitContainer(name: "StackB", managedObjectModel: StackBModel.make())

        let folder = URL.applicationSupportDirectory.appending(path: "StackB", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let privateURL = folder.appending(path: "private.sqlite")
        let sharedURL = folder.appending(path: "shared.sqlite")
        container.persistentStoreDescriptions = [
            Self.storeDescription(url: privateURL, scope: .private),
            Self.storeDescription(url: sharedURL, scope: .shared),
        ]
        container.loadPersistentStores { description, error in
            if let error {
                print("Stack B: failed to load \(description.url?.lastPathComponent ?? "store"): \(error)")
            }
        }

        let coordinator = container.persistentStoreCoordinator
        privateStore = coordinator.persistentStore(for: privateURL)
        sharedStore = coordinator.persistentStore(for: sharedURL)

        container.viewContext.automaticallyMergesChangesFromParent = true
        container.viewContext.mergePolicy = NSMergePolicy.mergeByPropertyObjectTrump

        if privateStore == nil || sharedStore == nil {
            append("Store load FAILED — check the console")
        }
        observeContainerEvents()
    }

    private static func storeDescription(url: URL, scope: CKDatabase.Scope) -> NSPersistentStoreDescription {
        let description = NSPersistentStoreDescription(url: url)
        let options = NSPersistentCloudKitContainerOptions(containerIdentifier: SpikeConfig.containerID)
        options.databaseScope = scope
        description.cloudKitContainerOptions = options
        description.setOption(true as NSNumber, forKey: NSPersistentHistoryTrackingKey)
        description.setOption(true as NSNumber, forKey: NSPersistentStoreRemoteChangeNotificationPostOptionKey)
        return description
    }

    /// Logs setup/import/export events so mirroring problems are visible on device.
    private func observeContainerEvents() {
        eventObserver = NotificationCenter.default.addObserver(
            forName: NSPersistentCloudKitContainer.eventChangedNotification,
            object: container,
            queue: .main
        ) { [weak self] notification in
            guard
                let event = notification.userInfo?[NSPersistentCloudKitContainer.eventNotificationUserInfoKey]
                    as? NSPersistentCloudKitContainer.Event,
                event.endDate != nil
            else { return }
            let kind = switch event.type {
            case .setup: "setup"
            case .import: "import"
            case .export: "export"
            @unknown default: "event"
            }
            let line = event.succeeded
                ? "\(kind) ok"
                : "\(kind) FAILED: \(event.error?.localizedDescription ?? "unknown error")"
            MainActor.assumeIsolated {
                self?.append(line)
                self?.shareRevision += 1
            }
        }
    }

    private func append(_ message: String) {
        log.insert(SpikeLog.line(message), at: 0)
        if log.count > 60 { log.removeLast() }
    }

    // MARK: Writes

    /// Central save hook: any change to a child bumps its trip's modifiedAt (spec §3 rule).
    func save() {
        let context = viewContext
        guard context.hasChanges else { return }
        let now = Date.now
        for object in context.insertedObjects.union(context.updatedObjects) {
            if let item = object as? SpikeItem {
                item.modifiedAt = now
                item.trip?.modifiedAt = now
            } else if let trip = object as? SpikeTrip {
                trip.modifiedAt = now
            }
        }
        do {
            try context.save()
        } catch {
            append("Save failed: \(error.localizedDescription)")
            context.rollback()
        }
    }

    func createTrip() {
        guard let privateStore else { return }
        let now = Date.now
        let trip = SpikeTrip(context: viewContext)
        viewContext.assign(trip, to: privateStore)
        trip.uuid = UUID()
        trip.title = "Trip \(now.formatted(date: .omitted, time: .shortened))"
        trip.notes = ""
        trip.createdAt = now

        for (index, name) in ["Flight SAN → OGG", "Hotel", "Beach day"].enumerated() {
            let item = SpikeItem(context: viewContext)
            viewContext.assign(item, to: privateStore)
            item.uuid = UUID()
            item.title = name
            item.createdAt = now.addingTimeInterval(Double(index))
            item.trip = trip
        }
        save()
        append("Created \(trip.title ?? "trip")")
    }

    /// Writes only the fields that actually changed, so the export carries just those keys.
    func apply(_ draft: SpikeTripSnapshot, to trip: SpikeTrip) {
        if trip.title != draft.title { trip.title = draft.title }
        if trip.notes != draft.notes { trip.notes = draft.notes }
        for itemDraft in draft.items {
            if let item = trip.sortedItems.first(where: { $0.uuid == itemDraft.id }), item.title != itemDraft.title {
                item.title = itemDraft.title
            }
        }
        save()
    }

    func addItem(to trip: SpikeTrip) {
        let item = SpikeItem(context: viewContext)
        if let store = trip.objectID.persistentStore {
            viewContext.assign(item, to: store)
        }
        item.uuid = UUID()
        item.title = "New item"
        item.createdAt = .now
        item.trip = trip
        save()
    }

    func deleteItem(_ id: UUID, from trip: SpikeTrip) {
        guard let item = trip.sortedItems.first(where: { $0.uuid == id }) else { return }
        trip.modifiedAt = .now
        viewContext.delete(item)
        save()
    }

    func deleteTrip(_ trip: SpikeTrip) {
        viewContext.delete(trip)
        save()
    }

    // MARK: Sharing

    func isOwner(_ trip: SpikeTrip) -> Bool {
        trip.objectID.persistentStore == privateStore
    }

    func canEdit(_ trip: SpikeTrip) -> Bool {
        container.canUpdateRecord(forManagedObjectWith: trip.objectID)
    }

    func existingShare(for trip: SpikeTrip) -> CKShare? {
        let shares = try? container.fetchShares(matching: [trip.objectID])
        return shares?[trip.objectID]
    }

    /// Returns the trip's share, creating one (and moving the graph into a share zone) if needed.
    func share(for trip: SpikeTrip) async throws -> CKShare {
        if let existing = existingShare(for: trip) { return existing }
        let (_, share, _) = try await container.share([trip], to: nil)
        share[CKShare.SystemFieldKey.title] = trip.title ?? "Trip"
        if let privateStore {
            _ = try await container.persistUpdatedShare(share, in: privateStore)
        }
        append("Created share for \(trip.title ?? "trip")")
        shareRevision += 1
        return share
    }

    func accept(_ metadata: CKShare.Metadata) async {
        guard let sharedStore else { return }
        do {
            _ = try await container.acceptShareInvitations(from: [metadata], into: sharedStore)
            append("Accepted share: \(metadata.share[CKShare.SystemFieldKey.title] as? String ?? "trip")")
        } catch {
            append("Accept FAILED: \(error.localizedDescription)")
        }
        shareRevision += 1
    }

    /// Participant only: removes me from the share and deletes the graph locally.
    func leave(_ trip: SpikeTrip) async {
        guard let sharedStore, let share = existingShare(for: trip) else { return }
        do {
            _ = try await container.purgeObjectsAndRecordsInZone(with: share.recordID.zoneID, in: sharedStore)
            append("Left shared trip")
        } catch {
            append("Leave FAILED: \(error.localizedDescription)")
        }
        shareRevision += 1
    }

    func sharingDidStop() {
        append("Stopped sharing")
        shareRevision += 1
    }
}
