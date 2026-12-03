import SwiftData
import SwiftUI

struct StackAListView: View {
    @Query(sort: \ATrip.modifiedAt, order: .reverse) private var trips: [ATrip]

    private var sync: StackASync { .shared }

    var body: some View {
        List {
            Section {
                ForEach(trips) { trip in
                    NavigationLink {
                        StackATripDetail(trip: trip)
                    } label: {
                        VStack(alignment: .leading) {
                            Text(trip.title.isEmpty ? "Untitled" : trip.title)
                            HStack {
                                Text(trip.isOwnedByMe ? "Mine" : "Shared with me")
                                Text("·")
                                Text("\(trip.items.count) items")
                            }
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }
                    }
                    .deleteDisabled(!trip.isOwnedByMe)
                }
                .onDelete { offsets in
                    offsets.map { trips[$0] }.forEach(sync.deleteTrip)
                }
            }
            SpikeLogSection(lines: sync.log)
        }
        .navigationTitle("Stack A · CKSyncEngine")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("New trip", systemImage: "plus", action: sync.createTrip)
            }
            ToolbarItem {
                Button("Sync now", systemImage: "arrow.triangle.2.circlepath") {
                    Task { await sync.syncNow() }
                }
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
        .onAppear(perform: sync.startIfNeeded)
    }
}

private struct StackATripDetail: View {
    let trip: ATrip
    @State private var errorMessage: String?
    @Environment(\.dismiss) private var dismiss

    private var sync: StackASync { .shared }

    private var snapshot: SpikeTripSnapshot {
        SpikeTripSnapshot(
            title: trip.title,
            notes: trip.notes,
            items: trip.sortedItems.map { SpikeItemSnapshot(id: $0.id, title: $0.title) }
        )
    }

    var body: some View {
        let isShared = sync.isShared(trip)
        let canEdit = sync.canEdit(trip)

        SpikeTripEditor(
            live: snapshot,
            canEdit: canEdit,
            onSave: { sync.apply($0, to: trip) },
            onAddItem: { sync.addItem(to: trip) },
            onDeleteItem: { sync.deleteItem($0, from: trip) }
        ) {
            Section("Sharing") {
                LabeledContent("Role", value: trip.isOwnedByMe ? "Owner" : "Participant")
                LabeledContent("Shared", value: isShared ? "Yes" : "No")
                LabeledContent("Permission", value: canEdit ? "Read & write" : "Read only")
                if trip.isOwnedByMe {
                    Button(isShared ? "Manage sharing…" : "Share trip…", systemImage: "person.crop.circle.badge.plus") {
                        Task { await share() }
                    }
                    if isShared {
                        Button("Stop sharing", systemImage: "person.crop.circle.badge.xmark", role: .destructive) {
                            Task { await sync.stopSharing(trip) }
                        }
                    }
                } else {
                    Button("Leave trip", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                        Task {
                            await sync.leave(trip)
                            dismiss()
                        }
                    }
                }
                if let errorMessage {
                    Text(errorMessage).foregroundStyle(.red)
                }
            }
        }
        .navigationTitle(trip.title.isEmpty ? "Trip" : trip.title)
        .task { await sync.refreshShareState(for: trip) }
    }

    private func share() async {
        do {
            let share = try await sync.share(for: trip)
            SpikeSharePresenter.present(share, container: SpikeConfig.container) {
                sync.sharingDidStop(for: trip)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
