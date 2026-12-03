import CoreData
import SwiftUI

struct StackBListView: View {
    @FetchRequest(sortDescriptors: [NSSortDescriptor(key: "modifiedAt", ascending: false)])
    private var trips: FetchedResults<SpikeTrip>

    private var store: StackBStore { .shared }

    var body: some View {
        List {
            Section {
                ForEach(trips, id: \.objectID) { trip in
                    NavigationLink {
                        StackBTripDetail(trip: trip)
                    } label: {
                        StackBTripRow(trip: trip)
                    }
                    .deleteDisabled(!store.isOwner(trip))
                }
                .onDelete { offsets in
                    offsets.map { trips[$0] }.forEach(store.deleteTrip)
                }
            }
            SpikeLogSection(lines: store.log)
        }
        .navigationTitle("Stack B · Core Data")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("New trip", systemImage: "plus", action: store.createTrip)
            }
        }
        .overlay {
            if trips.isEmpty {
                ContentUnavailableView(
                    "No trips",
                    systemImage: "suitcase",
                    description: Text("Tap + to create a trip with 3 child records.")
                )
            }
        }
    }
}

private struct StackBTripRow: View {
    @ObservedObject var trip: SpikeTrip
    private var store: StackBStore { .shared }

    var body: some View {
        VStack(alignment: .leading) {
            Text(trip.title ?? "Untitled")
            HStack {
                Text(store.isOwner(trip) ? "Mine" : "Shared with me")
                Text("·")
                Text("\(trip.sortedItems.count) items")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }
}

private struct StackBTripDetail: View {
    @ObservedObject var trip: SpikeTrip
    @State private var errorMessage: String?
    @Environment(\.dismiss) private var dismiss

    private var store: StackBStore { .shared }

    private var snapshot: SpikeTripSnapshot {
        SpikeTripSnapshot(
            title: trip.title ?? "",
            notes: trip.notes ?? "",
            items: trip.sortedItems.compactMap { item in
                item.uuid.map { SpikeItemSnapshot(id: $0, title: item.title ?? "") }
            }
        )
    }

    var body: some View {
        // Reading shareRevision re-evaluates share state after accept/stop/leave.
        let _ = store.shareRevision
        let isOwner = store.isOwner(trip)
        let isShared = store.existingShare(for: trip) != nil
        let canEdit = store.canEdit(trip)

        SpikeTripEditor(
            live: snapshot,
            canEdit: canEdit,
            onSave: { store.apply($0, to: trip) },
            onAddItem: { store.addItem(to: trip) },
            onDeleteItem: { store.deleteItem($0, from: trip) }
        ) {
            Section("Sharing") {
                LabeledContent("Role", value: isOwner ? "Owner" : "Participant")
                LabeledContent("Shared", value: isShared ? "Yes" : "No")
                LabeledContent("Permission", value: canEdit ? "Read & write" : "Read only")
                if isOwner {
                    Button(isShared ? "Manage sharing…" : "Share trip…", systemImage: "person.crop.circle.badge.plus") {
                        Task { await share() }
                    }
                } else {
                    Button("Leave trip", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                        Task {
                            await store.leave(trip)
                            dismiss()
                        }
                    }
                }
                if let errorMessage {
                    Text(errorMessage).foregroundStyle(.red)
                }
            }
        }
        .navigationTitle(trip.title ?? "Trip")
    }

    private func share() async {
        do {
            let share = try await store.share(for: trip)
            SpikeSharePresenter.present(share, container: SpikeConfig.container) {
                store.sharingDidStop()
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
