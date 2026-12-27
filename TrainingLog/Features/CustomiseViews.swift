import SwiftUI
import SwiftData

/// Which cards Home shows and in what order, what day tiles show, and the week.
struct HomeLayoutView: View {
    @Bindable private var store = Appearance.shared
    @AppStorage(DayTileSize.preference) private var tileSize: DayTileSize = .standard

    var body: some View {
        ThemedList {
            Section {
                ForEach($store.custom.homeCards) { $item in
                    Toggle(isOn: $item.on) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.card.title)
                            Text(item.card.hint).font(.footnote).foregroundStyle(DashboardStyle.secondary)
                        }
                    }
                }
                .onMove { store.custom.homeCards.move(fromOffsets: $0, toOffset: $1) }
            } header: {
                ListHeading("Cards on Home")
            } footer: {
                Note("Drag the handles to change the order.")
            }
            Section {
                Picker("Tile size", selection: $tileSize) {
                    ForEach(DayTileSize.allCases) { Text($0.rawValue).tag($0) }
                }
                .accessibilityIdentifier("home.tileSize")
                Toggle("Colour and icon per day", isOn: $store.custom.dayColours)
                ForEach(TileDetail.allCases) { detail in
                    Toggle(detail.rawValue, isOn: Binding {
                        store.custom.tileDetails.contains(detail)
                    } set: { on in
                        store.custom.tileDetails.removeAll { $0 == detail }
                        if on { store.custom.tileDetails.append(detail) }
                    })
                }
            } header: {
                ListHeading("Day tiles")
            } footer: {
                Note("Set each day's colour and icon by editing the day in Program days.")
            }
            Section(heading: "Week") {
                Picker("Week starts", selection: $store.custom.weekStartsSunday) {
                    Text("Monday").tag(false)
                    Text("Sunday").tag(true)
                }
                Stepper("Weekly goal: \(store.custom.weeklyGoal) \(store.custom.weeklyGoal == 1 ? "session" : "sessions")",
                        value: $store.custom.weeklyGoal, in: 1...14)
            }
        }
        .environment(\.editMode, .constant(.active))
        .navigationTitle("Home layout")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// What the logging screen shows and how entering sets behaves.
struct LoggingSettingsView: View {
    @Bindable private var store = Appearance.shared
    private let steps: [Double] = [0.5, 1.25, 2.5, 5]

    var body: some View {
        ThemedList {
            Section {
                Toggle("Use the classic set tracker", isOn: $store.custom.oldTracker)
                    .accessibilityIdentifier("logging.oldTracker")
            } header: {
                ListHeading("Classic tracker")
            } footer: {
                Note("Off: each set has a tick that saves it straight away. On: type your sets, then tap Save sets. Your workouts are the same either way. Extra sets and exercises you add or swap in for today only show with this off.")
            }
            Section(heading: "Show under each set") {
                Toggle("Last time", isOn: $store.custom.showLast)
                Toggle("Best at this weight", isOn: $store.custom.showBest)
                Toggle("Target", isOn: $store.custom.showTarget)
                Toggle("Reps in reserve", isOn: $store.custom.showRIR)
            }
            Section {
                Picker("Weight steps", selection: $store.custom.weightStep) {
                    ForEach(steps, id: \.self) { Text("\($0.kilogramText) kg").tag($0) }
                }
                if store.custom.oldTracker { Toggle("Next skips to reps", isOn: $store.custom.nextSkipsWeight) }
                Toggle("Haptics", isOn: $store.custom.haptics)
            } header: {
                ListHeading("Entering sets")
            } footer: {
                Note("Weight steps adds − and + buttons above the keyboard while you type a weight."
                     + (store.custom.oldTracker ? " Next skips to reps moves from one set's reps straight to the next set's reps, since weights are filled in for you." : "")
                     + " Haptics are the small taps you feel when you save, choose or finish something, in the whole app.")
            }
            Section(heading: "Targets") {
                Picker("Show target as", selection: $store.custom.targetStyle) {
                    ForEach(TargetStyle.allCases) { Text($0.rawValue).tag($0) }
                }
                Toggle("Suggest the next weight", isOn: $store.custom.suggestWeight)
            }
        }
        .navigationTitle("Logging")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Stats defaults, the lifts on the 1RM tab and the Physique measurements.
struct StatsSettingsView: View {
    @Bindable private var store = Appearance.shared
    @Query(sort: \IndexedExercise.name) private var logged: [IndexedExercise]
    @State private var pinning = false
    @State private var addingLift = false
    @State private var addingSite = false
    @State private var siteName = ""

    private var names: [String: String] {
        Dictionary(logged.map { ($0.key, $0.name) }, uniquingKeysWith: { first, _ in first })
    }

    var body: some View {
        ThemedList {
            Section {
                ForEach(store.custom.pinned, id: \.self) { key in
                    Text(names[key] ?? ExerciseCatalogue.byID[key]?.name ?? key)
                }
                .onDelete { store.custom.pinned.remove(atOffsets: $0) }
                .onMove { store.custom.pinned.move(fromOffsets: $0, toOffset: $1) }
                Button("Pin an exercise", systemImage: "pin") { pinning = true }
            } header: {
                ListHeading("Pinned exercises")
            } footer: {
                Note("Pinned exercises appear as shortcuts at the top of Stats.")
            }
            Section(heading: "Charts") {
                Picker("Default period", selection: $store.custom.defaultMonths) {
                    Text("1 month").tag(1)
                    Text("3 months").tag(3)
                    Text("6 months").tag(6)
                    Text("1 year").tag(12)
                    Text("All time").tag(0)
                }
                Picker("Chart style", selection: $store.custom.chartStyle) {
                    ForEach(ChartStyle.allCases) { Text($0.rawValue).tag($0) }
                }
                Toggle("Show every point", isOn: $store.custom.showPoints)
                Picker("1RM formula", selection: $store.custom.formula) {
                    ForEach(OneRMFormula.allCases) { Text($0.rawValue).tag($0) }
                }
            }
            Section {
                ForEach($store.custom.lifts) { $lift in
                    HStack {
                        Circle().fill(lift.colour.colour).frame(width: 12, height: 12)
                        TextField("Name", text: $lift.name)
                        Menu {
                            Picker("Colour", selection: $lift.colour) {
                                ForEach(DayColour.allCases) { Text($0.name).tag($0) }
                            }
                        } label: {
                            Text(lift.colour.name).font(.subheadline)
                        }
                    }
                    // iOS starts the line at the last text in the row, which is the colour's name.
                    .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
                }
                .onDelete { store.custom.lifts.remove(atOffsets: $0) }
                .onMove { store.custom.lifts.move(fromOffsets: $0, toOffset: $1) }
                Button("Add lift", systemImage: "plus") { addingLift = true }
            } header: {
                ListHeading("1RM tab")
            } footer: {
                Note("Tested 1RMs you've logged for removed lifts are kept and still listed in 1RM history.")
            }
            Section(heading: "Physique") {
                ForEach(store.custom.measurementSites, id: \.self) { Text($0) }
                    .onDelete { store.custom.measurementSites.remove(atOffsets: $0) }
                    .onMove { store.custom.measurementSites.move(fromOffsets: $0, toOffset: $1) }
                Button("Add measurement site", systemImage: "plus") {
                    siteName = ""
                    addingSite = true
                }
                Picker("Rolling average", selection: $store.custom.rollingDays) {
                    Text("7 days").tag(7)
                    Text("14 days").tag(14)
                    Text("30 days").tag(30)
                }
                Toggle("Show BMI card", isOn: $store.custom.showBMI)
            }
        }
        .toolbar { EditButton() }
        .navigationTitle("Stats and records")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $pinning) { PinExercisePicker() }
        .sheet(isPresented: $addingLift) {
            ExercisePicker { name, entry in
                let key = ExerciseCatalogue.key(name, id: entry?.id)
                guard !store.custom.lifts.contains(where: { $0.key == key }) else { return }
                let used = Set(store.custom.lifts.map(\.colour))
                let colour = DayColour.allCases.first { !used.contains($0) } ?? .grey
                store.custom.lifts.append(TrackedLift(key: key, name: name, colour: colour))
            }
        }
        .alert("Add measurement site", isPresented: $addingSite) {
            TextField("Name, e.g. Neck", text: $siteName)
            Button("Cancel", role: .cancel) {}
            Button("Add") {
                let name = String(siteName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
                if !name.isEmpty, !store.custom.measurementSites.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) {
                    store.custom.measurementSites.append(name)
                }
            }
        }
    }
}

/// Choose exercises to pin to the top of Stats.
private struct PinExercisePicker: View {
    var body: some View { Rereadable { PinList() } }
}

private struct PinList: View {
    @Environment(\.readAgain) private var readAgain
    @Bindable private var store = Appearance.shared
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \IndexedExercise.name) private var logged: [IndexedExercise]
    @State private var search = ""

    var body: some View {
        NavigationStack {
            List(logged.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }) { row in
                Button {
                    if let index = store.custom.pinned.firstIndex(of: row.key) {
                        store.custom.pinned.remove(at: index)
                    } else {
                        store.custom.pinned.append(row.key)
                    }
                } label: {
                    HStack {
                        Text(row.name).foregroundStyle(.primary)
                        Spacer()
                        if store.custom.pinned.contains(row.key) { Image(systemName: "pin.fill") }
                    }
                }
            }
            .overlay {
                if _logged.fetchError != nil {
                    ReadFailure(what: "your exercises", retry: readAgain).padding(16)
                } else if logged.isEmpty {
                    ContentUnavailableView("No exercises yet", systemImage: "pin",
                                           description: Text("Exercises appear here once you've logged them."))
                }
            }
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Exercise name")
            .navigationTitle("Pin exercises")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}

/// Colour and icon for one program day.
struct DayStyleEditor: View {
    @Binding var style: DayStyle

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    ForEach(DayColour.allCases) { colour in
                        Button {
                            style.colour = colour
                        } label: {
                            Circle().fill(colour.colour).frame(width: 30, height: 30)
                                .overlay { Circle().strokeBorder(Color.primary, lineWidth: style.colour == colour ? 3 : 0) }
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(PressStyle())
                        .accessibilityLabel(colour.name)
                        .accessibilityAddTraits(style.colour == colour ? .isSelected : [])
                    }
                }
            }
            .scrollIndicators(.hidden)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 5), spacing: 6) {
                ForEach(DayStyle.icons, id: \.self) { icon in
                    Button {
                        style.icon = icon
                    } label: {
                        Image(systemName: icon)
                            .font(.title3)
                            .foregroundStyle(style.icon == icon ? style.colour.colour : DashboardStyle.secondary)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(style.icon == icon ? style.colour.colour.opacity(0.18) : Color.clear,
                                        in: RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityLabel(DayStyle.spokenName(icon))
                    .accessibilityAddTraits(style.icon == icon ? .isSelected : [])
                }
            }
        }
        .padding(.vertical, 4)
    }
}
