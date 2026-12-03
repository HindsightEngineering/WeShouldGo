import PhotosUI
import SwiftData
import SwiftUI
import WeShouldGoDomain

/// Value copy of the editable trip fields, so Cancel never touches the store.
private struct TripDraft {
    var title = ""
    var destinationName = ""
    var destinationLatitude: Double?
    var destinationLongitude: Double?
    var status: TripStatus = .planning
    var hasDates = false
    var start = LocalDate.today().adding(days: 30)
    var end = LocalDate.today().adding(days: 33)
    var datesAreTentative = false
    var targetWindow = ""
    var timeZoneID = TimeZone.current.identifier
    var travelerIDs: [UUID] = []
    var tagsText = ""
    var showNapBlocks = true
    var coverImageData: Data?
    var coverThumbnailData: Data?

    init() {}

    init(_ trip: Trip) {
        title = trip.title
        destinationName = trip.destinationName
        destinationLatitude = trip.destinationLatitude
        destinationLongitude = trip.destinationLongitude
        status = trip.status
        hasDates = trip.start != nil
        start = trip.start ?? start
        end = trip.end ?? trip.start ?? end
        datesAreTentative = trip.datesAreTentative
        targetWindow = trip.targetWindow
        timeZoneID = trip.timeZoneID
        travelerIDs = trip.travelerIDs
        tagsText = trip.tags.joined(separator: ", ")
        showNapBlocks = trip.showNapBlocks
        coverImageData = trip.coverImageData
        coverThumbnailData = trip.coverThumbnailData
    }

    func apply(to trip: Trip) {
        trip.title = title.trimmingCharacters(in: .whitespaces)
        trip.destinationName = destinationName
        trip.destinationLatitude = destinationLatitude
        trip.destinationLongitude = destinationLongitude
        trip.status = status
        trip.start = hasDates ? start : nil
        trip.end = hasDates ? max(start, end) : nil
        trip.datesAreTentative = hasDates && datesAreTentative
        trip.targetWindow = targetWindow
        trip.timeZoneID = timeZoneID
        trip.travelerIDs = travelerIDs
        trip.tags = tagsText.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty }
        trip.showNapBlocks = showNapBlocks
        trip.coverImageData = coverImageData
        trip.coverThumbnailData = coverThumbnailData
    }
}

/// Create (trip == nil) or edit a trip's basics.
struct TripEditorSheet: View {
    let trip: Trip?

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Query(sort: [SortDescriptor(\Traveler.sortOrder), SortDescriptor(\Traveler.createdAt)]) private var travelers: [Traveler]
    @State private var draft = TripDraft()
    @State private var didLoad = false
    @State private var photoItem: PhotosPickerItem?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Trip name", text: $draft.title)
                        .font(.title3)
                    HStack {
                        TextField("Destination", text: $draft.destinationName)
                            .textContentType(.addressCity)
                        PlaceSearchButton(title: "Find", initialQuery: draft.destinationName) { result in
                            draft.destinationName = result.name
                            draft.destinationLatitude = result.latitude
                            draft.destinationLongitude = result.longitude
                            if let zone = result.timeZoneID { draft.timeZoneID = zone }
                        }
                        .labelStyle(.iconOnly)
                    }
                    Picker("Status", selection: $draft.status) {
                        ForEach(TripStatus.allCases, id: \.self) { status in
                            Label(status.label, systemImage: status.symbol).tag(status)
                        }
                    }
                }

                Section("When") {
                    Toggle("Set dates", isOn: $draft.hasDates.animation())
                    if draft.hasDates {
                        DatePicker("Start", selection: floating(\.start), displayedComponents: .date)
                        DatePicker("End", selection: floating(\.end), in: draft.start.floatingDate..., displayedComponents: .date)
                        if app.calendarOverlay.hasAccess {
                            BusyDayStrip(start: draft.start, end: max(draft.start, draft.end), overlay: app.calendarOverlay)
                        }
                        Toggle("Dates are tentative", isOn: $draft.datesAreTentative)
                    }
                    TextField("Target window (e.g. Presidents Day weekend 2027)", text: $draft.targetWindow)
                    TimeZonePicker(title: "Trip time zone", identifier: $draft.timeZoneID)
                }
                .environment(\.timeZone, .gmt)

                Section {
                    if travelers.isEmpty {
                        Text("Add your family in the Family tab to assign people to trips.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(travelers) { traveler in
                        Toggle(isOn: Binding(
                            get: { draft.travelerIDs.contains(traveler.id) },
                            set: { isOn in
                                if isOn {
                                    draft.travelerIDs.append(traveler.id)
                                } else {
                                    draft.travelerIDs.removeAll { $0 == traveler.id }
                                }
                            }
                        )) {
                            HStack {
                                TravelerBadge(traveler: traveler)
                                Text(traveler.name)
                            }
                        }
                    }
                } header: {
                    Text("Who's going")
                }

                Section("Details") {
                    TextField("Tags (snow, beach, hiking…)", text: $draft.tagsText)
                        .autocorrectionDisabled()
                    Toggle("Show nap & bedtime blocks", isOn: $draft.showNapBlocks)
                    // PhotosPicker's label closure is nonisolated: capture values first.
                    let hasCover = draft.coverImageData != nil
                    let thumbnail = draft.coverThumbnailData
                    PhotosPicker(selection: $photoItem, matching: .images) {
                        HStack {
                            Label(hasCover ? "Change cover photo" : "Add cover photo", systemImage: "photo")
                            Spacer()
                            CoverThumbnail(data: thumbnail, symbol: "photo", size: 44)
                        }
                    }
                    if draft.coverImageData != nil {
                        Button("Remove cover photo", role: .destructive) {
                            draft.coverImageData = nil
                            draft.coverThumbnailData = nil
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(trip == nil ? "New Trip" : "Edit Trip")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(trip == nil ? "Create" : "Done", action: save)
                        .disabled(draft.title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear(perform: load)
            .onChange(of: photoItem) { _, item in
                Task { await loadPhoto(item) }
            }
        }
    }

    private func floating(_ keyPath: WritableKeyPath<TripDraft, LocalDate>) -> Binding<Date> {
        let day = $draft[dynamicMember: keyPath]
        return Binding(
            get: { day.wrappedValue.floatingDate },
            set: { day.wrappedValue = LocalDate(floating: $0) }
        )
    }

    private func load() {
        guard !didLoad else { return }
        didLoad = true
        if let trip {
            draft = TripDraft(trip)
        } else {
            // Everyone in the family goes by default.
            draft.travelerIDs = travelers.map(\.id)
        }
    }

    private func loadPhoto(_ item: PhotosPickerItem?) async {
        guard let item, let data = try? await item.loadTransferable(type: Data.self) else { return }
        draft.coverImageData = ImageData.downscaled(data, maxPixel: 2400) ?? data
        draft.coverThumbnailData = ImageData.downscaled(data, maxPixel: 240)
    }

    private func save() {
        let target = trip ?? app.repository.newTrip(title: draft.title)
        draft.apply(to: target)
        if trip == nil, target.status == .planning, !draft.hasDates {
            target.status = .idea
        }
        app.repository.trySave()
        if trip == nil { app.selectedTripID = target.id }
        dismiss()
    }
}

/// Days around the chosen dates with a dot where my calendar has events (spec §6.23).
private struct BusyDayStrip: View {
    let start: LocalDate
    let end: LocalDate
    let overlay: CalendarOverlay

    var body: some View {
        let first = start.adding(days: -3)
        let last = end.adding(days: 3)
        let busy = overlay.busyDays(from: first, to: last)
        let days = (0...max(0, first.days(until: last))).map { first.adding(days: $0) }
        VStack(alignment: .leading, spacing: 4) {
            Text("Your calendar").font(.caption).foregroundStyle(.secondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(days, id: \.self) { day in
                        let inTrip = day >= start && day <= end
                        VStack(spacing: 2) {
                            Text("\(day.day)")
                                .font(.caption.monospacedDigit())
                                .fontWeight(inTrip ? .semibold : .regular)
                            Circle()
                                .fill(busy.contains(day) ? Color.orange : .clear)
                                .frame(width: 6, height: 6)
                        }
                        .frame(width: 28, height: 36)
                        .background(inTrip ? Color.accentColor.opacity(0.15) : .clear, in: .rect(cornerRadius: 6))
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Text("\(Fmt.day(day))\(busy.contains(day) ? String(localized: ", busy") : "")"))
                    }
                }
            }
        }
    }
}

#Preview {
    TripEditorSheet(trip: nil)
        .previewEnvironment()
}
