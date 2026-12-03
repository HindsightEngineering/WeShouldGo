// Phase 0 sync spike — shared plumbing for both stacks.
// Throwaway code: Phase 2 replaces this with the production sync layer.

import CloudKit
import WeShouldGoDomain
import WeShouldGoSync
import SwiftUI
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

enum SpikeConfig {
    static let containerID = "iCloud.com.kylehamilton.weshouldgo"
    static var container: CKContainer { CKContainer(identifier: containerID) }

    /// Which stack this install runs ("A" or "B"). Only one runs per install so the two
    /// stacks never see each other's zones in the shared database.
    static let activeStackKey = "spike.activeStack"
}

/// Routes an accepted share invitation to the stack that created it.
@MainActor
enum SpikeShareRouter {
    static func accept(_ metadata: CKShare.Metadata) {
        let zoneName = metadata.share.recordID.zoneID.zoneName
        // Production zones (wsg.*) go to the real sync service.
        if zoneName.hasPrefix(SyncZone.prefix), let sync = AppModel.current?.cloudSync {
            Task { await sync.accept(metadata) }
            return
        }
        if zoneName.hasPrefix(StackASync.tripZonePrefix) {
            UserDefaults.standard.set("A", forKey: SpikeConfig.activeStackKey)
            Task { await StackASync.shared.accept(metadata) }
        } else {
            UserDefaults.standard.set("B", forKey: SpikeConfig.activeStackKey)
            Task { await StackBStore.shared.accept(metadata) }
        }
    }
}

// MARK: - App & scene delegates (share acceptance)

#if os(iOS)
final class SpikeAppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        // CloudKit pushes drive both CKSyncEngine and NSPersistentCloudKitContainer.
        application.registerForRemoteNotifications()
        return true
    }

    func application(
        _ application: UIApplication,
        configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        configuration.delegateClass = SpikeSceneDelegate.self
        return configuration
    }
}

final class SpikeSceneDelegate: NSObject, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        // Cold launch from a share link.
        if let metadata = connectionOptions.cloudKitShareMetadata {
            SpikeShareRouter.accept(metadata)
        }
    }

    func windowScene(_ windowScene: UIWindowScene, userDidAcceptCloudKitShareWith cloudKitShareMetadata: CKShare.Metadata) {
        SpikeShareRouter.accept(cloudKitShareMetadata)
    }
}
#elseif os(macOS)
final class SpikeAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.registerForRemoteNotifications()
    }

    func application(_ application: NSApplication, userDidAcceptCloudKitShareWith metadata: CKShare.Metadata) {
        SpikeShareRouter.accept(metadata)
    }
}
#endif

// MARK: - System sharing UI

@MainActor
enum SpikeSharePresenter {
    /// Presents the system sharing UI for an existing (already saved) share.
    static func present(_ share: CKShare, container: CKContainer, onStopSharing: @escaping @MainActor () -> Void) {
        #if os(iOS)
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        guard var top = scene?.keyWindow?.rootViewController else { return }
        while let presented = top.presentedViewController { top = presented }

        let controller = UICloudSharingController(share: share, container: container)
        controller.availablePermissions = [.allowPrivate, .allowReadWrite, .allowReadOnly]
        delegate.onStopSharing = onStopSharing
        controller.delegate = delegate
        controller.popoverPresentationController?.sourceView = top.view
        controller.popoverPresentationController?.sourceRect = CGRect(
            x: top.view.bounds.midX, y: top.view.bounds.midY, width: 1, height: 1
        )
        top.present(controller, animated: true)
        #elseif os(macOS)
        let provider = NSItemProvider()
        provider.registerCloudKitShare(share, container: container)
        NSSharingService(named: .cloudSharing)?.perform(withItems: [provider])
        #endif
    }

    #if os(iOS)
    private static let delegate = SpikeSharingDelegate()
    #endif
}

#if os(iOS)
final class SpikeSharingDelegate: NSObject, UICloudSharingControllerDelegate {
    var onStopSharing: (@MainActor () -> Void)?

    func cloudSharingController(_ csc: UICloudSharingController, failedToSaveShareWithError error: any Error) {
        print("Spike: sharing controller failed to save share: \(error)")
    }

    func itemTitle(for csc: UICloudSharingController) -> String? {
        csc.share?[CKShare.SystemFieldKey.title] as? String
    }

    func cloudSharingControllerDidStopSharing(_ csc: UICloudSharingController) {
        onStopSharing?()
    }
}
#endif

// MARK: - Shared editor used by both stacks

struct SpikeItemSnapshot: Identifiable, Equatable {
    let id: UUID
    var title: String
}

/// A plain-value copy of a trip so both stacks can share one editor.
struct SpikeTripSnapshot: Equatable {
    var title: String
    var notes: String
    var items: [SpikeItemSnapshot]
}

/// Edits a draft copy and only writes on Save, so each device's offline edit is one
/// deliberate change (makes the "edit different fields offline" test easy to control).
struct SpikeTripEditor<Header: View>: View {
    let live: SpikeTripSnapshot
    let canEdit: Bool
    let onSave: (SpikeTripSnapshot) -> Void
    let onAddItem: () -> Void
    let onDeleteItem: (UUID) -> Void
    @ViewBuilder let header: () -> Header

    @State private var draft: SpikeTripSnapshot

    init(
        live: SpikeTripSnapshot,
        canEdit: Bool,
        onSave: @escaping (SpikeTripSnapshot) -> Void,
        onAddItem: @escaping () -> Void,
        onDeleteItem: @escaping (UUID) -> Void,
        @ViewBuilder header: @escaping () -> Header
    ) {
        self.live = live
        self.canEdit = canEdit
        self.onSave = onSave
        self.onAddItem = onAddItem
        self.onDeleteItem = onDeleteItem
        self.header = header
        _draft = State(initialValue: live)
    }

    private var isDirty: Bool { draft != live }

    var body: some View {
        Form {
            header()

            Section("Trip") {
                TextField("Title", text: $draft.title)
                TextField("Notes", text: $draft.notes, axis: .vertical)
            }
            .disabled(!canEdit)

            Section("Child records") {
                ForEach($draft.items) { $item in
                    TextField("Item", text: $item.title)
                }
                .onDelete { offsets in
                    offsets.map { draft.items[$0].id }.forEach(onDeleteItem)
                }
                .deleteDisabled(!canEdit)

                Button("Add item", systemImage: "plus", action: onAddItem)
            }
            .disabled(!canEdit)
        }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { onSave(draft) }
                    .disabled(!isDirty || !canEdit)
            }
        }
        .onChange(of: live) { oldValue, newValue in
            // Pull in remote changes unless the user has unsaved edits.
            if draft == oldValue { draft = newValue }
        }
    }
}

struct SpikeLogSection: View {
    let lines: [String]

    var body: some View {
        Section("Sync log (newest first)") {
            if lines.isEmpty {
                Text("No events yet").foregroundStyle(.secondary)
            }
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Text(line)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
            }
        }
    }
}

enum SpikeLog {
    static func line(_ message: String) -> String {
        "\(Date.now.formatted(date: .omitted, time: .standard))  \(message)"
    }
}
