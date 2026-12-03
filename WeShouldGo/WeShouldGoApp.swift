import SwiftData
import SwiftUI

@main
struct WeShouldGoApp: App {
    #if os(iOS)
    @UIApplicationDelegateAdaptor private var appDelegate: SpikeAppDelegate
    #elseif os(macOS)
    @NSApplicationDelegateAdaptor private var appDelegate: SpikeAppDelegate
    #endif

    @State private var app = AppModel(container: AppModel.makeContainer(), usesCloudSync: true)

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(app)
                .modelContainer(app.container)
                .task {
                    app.seedReferenceDataIfNeeded()
                    app.reminders.scheduleReplan()
                }
        }
        .commands {
            AppCommands(app: app)
        }

        // "Open in New Window" for a single trip (iPad/Mac, spec §8.3).
        WindowGroup("Trip", for: UUID.self) { $tripID in
            TripWindow(tripID: tripID)
                .environment(app)
                .modelContainer(app.container)
        }
    }
}

struct AppCommands: Commands {
    let app: AppModel

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Trip") {
                app.selectedTab = .trips
                app.isShowingNewTrip = true
            }
            .keyboardShortcut("n")
        }
        CommandGroup(after: .textEditing) {
            Button("Search Trips") {
                app.selectedTab = .search
            }
            .keyboardShortcut("f")
        }
    }
}

private struct TripWindow: View {
    let tripID: UUID?
    @Environment(AppModel.self) private var app

    var body: some View {
        if let tripID, let trip = app.trip(id: tripID) {
            NavigationStack {
                TripDetailView(trip: trip)
            }
        } else {
            ContentUnavailableView("Trip not found", systemImage: "suitcase")
        }
    }
}
