# We Should Go — Build Progress

Source of truth for continuing work across context resets. Spec = the "We Should Go — Family Trip Planner (App Spec)" brief (save a copy as SPEC.md in this folder).
Update this file at the end of every step.

## Current phase: 0 — Sync spike (BLOCKED on kickoff answers)

### Phase 0 steps
- [x] 0.1 Re-check SwiftData CloudKit sharing in current SDK (iOS/macOS 27.2 SDK, 2026-12-02):
      `ModelConfiguration.CloudKitDatabase` still only has `.automatic`, `.private(_:)`, `.none`. **No sharing.** Spec §4 decision still applies.
- [x] 0.2 Kickoff answers (2026-12-02):
      - Bundle ID `com.kylehamilton.weshouldgo`; container `iCloud.com.kylehamilton.weshouldgo`
      - User will create a new multiplatform Xcode project named **WeShouldGo** and tell me its location.
        This "Untitled Project" folder is obsolete then; move PROGRESS.md (and SPEC.md) into the new project root.
      - Two devices/Apple IDs aren't ready yet: build the spike + checklist now; the user tests later.
- [ ] 0.2b WAITING: user creates the WeShouldGo project and shares its path
- [ ] 0.3 Fix project settings (deployment target 26, platforms iOS/iPadOS/macOS only, Swift 6)
- [ ] 0.4 Spike target(s): stack B (Core Data + NSPersistentCloudKitContainer share) — try first
- [ ] 0.5 Spike: stack A (SwiftData + CKSyncEngine, zone-per-trip + zone-wide CKShare)
- [ ] 0.6 DECISIONS.md + SHARING_CHECKLIST.md (manual regression checklist)
- [ ] 0.7 User runs the checklist 3× on two real devices with two Apple IDs → record result → pick stack

## Project facts
- Xcode project: "Untitled Project.xcodeproj", single target `MyApp` (placeholder template)
- Team: U3WR73DB4R. Bundle ID is a placeholder (`devplaceholder.*.MyApp`)
- Current target settings: deployment 27.2 everywhere, platforms include visionOS, Swift 5 mode, MainActor default isolation

## Later phases
Phase 1–5 not started. See spec §10.
