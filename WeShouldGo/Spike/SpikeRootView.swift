import CoreData
import SwiftData
import SwiftUI

/// Phase 0 entry point: pick one sync stack per install.
struct SpikeRootView: View {
    @AppStorage(SpikeConfig.activeStackKey) private var activeStack = ""

    var body: some View {
        switch activeStack {
        case "A":
            NavigationStack {
                StackAListView()
            }
            .modelContainer(StackASync.shared.modelContainer)
        case "B":
            NavigationStack {
                StackBListView()
            }
            .environment(\.managedObjectContext, StackBStore.shared.viewContext)
        default:
            chooser
        }
    }

    private var chooser: some View {
        NavigationStack {
            Form {
                Section {
                    Button("Stack A — SwiftData + CKSyncEngine") { activeStack = "A" }
                    Button("Stack B — Core Data + NSPersistentCloudKitContainer") { activeStack = "B" }
                } header: {
                    Text("Choose the sync stack for this install")
                } footer: {
                    Text("Use the same stack on both devices. Delete and reinstall the app before switching stacks. Opening a share link picks the right stack automatically.")
                }
            }
            .navigationTitle("Sync Spike")
        }
    }
}

#Preview {
    SpikeRootView()
}
