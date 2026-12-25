import SwiftUI
import SwiftData

struct ExercisePicker: View {
    @Environment(\.dismiss) private var dismiss
    let choose: (String, CatalogueEntry?) -> Void
    var body: some View {
        NavigationStack {
            ExerciseLibrary { name, entry in choose(name, entry); dismiss() }
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}

/// Exercise names only. Your own exercises are read once when the screen opens, from saved
/// custom exercises, the set table, plans and 1RM records.
struct ExerciseLibrary: View {
    var choose: ((String, CatalogueEntry?) -> Void)? = nil
    @Environment(\.modelContext) private var context
    @Query(sort: \CustomExercise.name) private var savedExercises: [CustomExercise]
    @State private var saveFailed = false
    @State private var search = ""
    @State private var yourNames: [String] = []
    @State private var usedKeys = Set<String>()
    /// The program day each exercise is on.
    @State private var dayNames: [String: String] = [:]
    @State private var unreadable = false
    @State private var attempt = 0
    @Environment(\.appAccent) private var accent

    private var term: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var matches: [CatalogueEntry] {
        let query = term
        let rows = query.isEmpty ? ExerciseCatalogue.entries : ExerciseCatalogue.entries.filter { entry in
            (ExerciseCatalogue.searchNames[entry.id] ?? []).contains { $0.localizedCaseInsensitiveContains(query) }
        }
        guard let exact = ExerciseCatalogue.names[query.lowercased()],
              let index = rows.firstIndex(where: { $0.id == exact }) else { return rows }
        var ordered = rows
        ordered.insert(ordered.remove(at: index), at: 0)
        return ordered
    }

    var body: some View {
        let custom = yourNames.filter { term.isEmpty || $0.localizedCaseInsensitiveContains(term) }
        let all = matches
        let used = all.filter { usedKeys.contains($0.id) }
        let rows = all.filter { !usedKeys.contains($0.id) }
        ThemedList {
            if unreadable {
                ReadFailure(what: "the exercises you’ve used") { attempt += 1 }
                    .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
            }
            if !custom.isEmpty || !used.isEmpty {
                Section(heading: "Used before") {
                    ForEach(used) { catalogueRow($0, detail: dayNames[$0.id] ?? "") }
                    ForEach(custom, id: \.self) { name in
                        if choose != nil {
                            Button { saveCustom(name) } label: { ValueRow(name, value: "Yours").contentShape(Rectangle()) }
                                .buttonStyle(PressStyle())
                        } else {
                            NavigationLink { LiftHistory(name: name) } label: { ValueRow(name, value: "Yours") }
                        }
                    }
                }
            }
            if !rows.isEmpty {
                Section(heading: "All exercises") {
                    ForEach(rows) { catalogueRow($0) }
                }
            } else if all.isEmpty && custom.isEmpty {
                Text("No exercise matches “\(term)”.").foregroundStyle(DashboardStyle.secondary)
            }
            if CustomExercise.canSave(term), !savedExercises.contains(where: { $0.key == ExerciseCatalogue.key(term) }) {
                Section {
                    Button { saveCustom(term) } label: {
                        Label("Add “\(term)” as your own exercise", systemImage: "plus").fontWeight(.semibold)
                            .foregroundStyle(accent.accent).multilineTextAlignment(.leading)
                    }
                    .accessibilityIdentifier("catalogue.addCustom")
                }
            }
            Section {} footer: {
                Link("Exercise names from RepDB (repdb.co)", destination: URL(string: "https://repdb.co")!)
                    .font(.footnote)
            }
        }
        .alert("Couldn’t save your exercise", isPresented: $saveFailed) { Button("OK") {} } message: { Text("Nothing was changed. Try again.") }
        .navigationTitle(choose == nil ? "Exercise library" : "Add exercise")
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search names")
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .task(id: [savedExercises.count, attempt]) { load() }
    }

    private func load() {
        do {
            yourNames = try loadYourNames()
            usedKeys = Set(try context.fetch(FetchDescriptor<IndexedExercise>()).map(\.key))
            unreadable = _savedExercises.fetchError != nil
        } catch { unreadable = true }
    }

    @ViewBuilder private func catalogueRow(_ row: CatalogueEntry, detail: String = "") -> some View {
        if let choose {
            Button {
                choose(row.name, row)
            } label: {
                ValueRow(row.name, value: detail).contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            .accessibilityLabel("Add \(row.name)")
            .accessibilityValue(detail)
            .accessibilityIdentifier("catalogue.add." + row.id)
        } else {
            NavigationLink { LiftHistory(name: row.name, exerciseKey: row.id) } label: { ValueRow(row.name, value: detail) }
                .accessibilityIdentifier("catalogue.history." + row.id)
        }
    }

    private func loadYourNames() throws -> [String] {
        var names = Dictionary(savedExercises.map { ($0.key, $0.name) }, uniquingKeysWith: { first, _ in first })
        func add(_ name: String) {
            guard CustomExercise.canSave(name) else { return }
            let key = ExerciseCatalogue.key(name)
            if names[key] == nil { names[key] = name }
        }
        var logged = FetchDescriptor<IndexedExercise>(predicate: #Predicate { $0.key.starts(with: "custom:") })
        logged.propertiesToFetch = [\.name]
        for row in try context.fetch(logged) { add(row.name) }
        var onDays: [String: String] = [:]
        for plan in try context.fetch(FetchDescriptor<TrainingPlan>(sortBy: [SortDescriptor(\.title)])) {
            // One damaged day doesn't hide the rest of the library.
            for item in (try? plan.items()) ?? [] {
                add(item.name)
                let key = ExerciseCatalogue.key(item.name, id: item.catalogueID)
                if onDays[key] == nil { onDays[key] = plan.title }
            }
        }
        dayNames = onDays
        let maxes = try context.fetch(FetchDescriptor<OneRepMax>(predicate: #Predicate { $0.exerciseKey.starts(with: "custom:") }))
        for record in maxes { add(record.exerciseName) }
        return names.values.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private func saveCustom(_ name: String) {
        guard CustomExercise.canSave(name) else { return }
        let key = ExerciseCatalogue.key(name)
        do {
            let request = FetchDescriptor<CustomExercise>(predicate: #Predicate { $0.key == key })
            if let existing = try context.fetch(request).first {
                choose?(existing.name, nil)
            } else {
                let exercise = CustomExercise(name: name)
                context.insert(exercise)
                try context.save()
                choose?(exercise.name, nil)
            }
        } catch {
            context.rollback()
            saveFailed = true
        }
    }
}

/// Reads a lift's logged sets a page at a time, newest workout first. Values are copied out of the
/// set table, so a list never holds rows that a later edit deletes.
struct LiftHistoryPages {
    struct Line: Identifiable {
        let id: Int
        let note: String
        let kind: String?
        let summary: String
    }

    struct Workout: Identifiable {
        let id: UUID
        let date: Date
        var lines: [Line]
    }

    static let pageSize = 100

    private(set) var workouts: [Workout] = []
    /// Every set has been read.
    private(set) var finished = false
    /// How many set rows have been read.
    private(set) var offset = 0
    /// The last workout read. The next page may hold more of its sets, so it waits to be shown.
    private var partial: Workout?

    mutating func loadNext(_ key: String, in context: ModelContext, size: Int = LiftHistoryPages.pageSize) throws {
        guard !finished else { return }
        var request = FetchDescriptor<IndexedWorkoutSet>(
            predicate: #Predicate { $0.exerciseKey == key },
            sortBy: [SortDescriptor(\IndexedWorkoutSet.startedAt, order: .reverse),
                     SortDescriptor(\IndexedWorkoutSet.movementPosition),
                     SortDescriptor(\IndexedWorkoutSet.position)])
        request.fetchLimit = size
        request.fetchOffset = offset
        let rows = try context.fetch(request)
        for row in rows {
            let line = Line(id: offset, note: row.notes, kind: row.kind, summary: row.kind == nil ? "" : row.loggedSet.detail)
            offset += 1
            if partial?.id == row.sessionID {
                partial?.lines.append(line)
            } else if let index = workouts.lastIndex(where: { $0.id == row.sessionID }) {
                // Two workouts can share a start time, which mixes their sets.
                workouts[index].lines.append(line)
            } else {
                if let partial { workouts.append(partial) }
                partial = Workout(id: row.sessionID, date: row.startedAt, lines: [line])
            }
        }
        if rows.count < size {
            if let partial { workouts.append(partial) }
            partial = nil
            finished = true
        }
    }
}

struct LiftHistory: View {
    let name: String
    private let key: String
    @Environment(\.modelContext) private var context
    @State private var pages = LiftHistoryPages()
    @State private var failed = false

    init(name: String, exerciseKey: String? = nil) {
        self.name = name
        key = exerciseKey ?? ExerciseCatalogue.key(name)
    }

    var body: some View {
        ThemedList {
            if pages.finished && pages.workouts.isEmpty {
                Text("No completed sessions for this exercise.").foregroundStyle(DashboardStyle.secondary)
            }
            ForEach(pages.workouts) { workout in
                Section(heading: workout.date.formatted(.australian(.abbreviated, .shortened))) {
                    ForEach(workout.lines) { line in
                        if !line.note.isEmpty { Text(line.note).foregroundStyle(DashboardStyle.secondary) }
                        if let kind = line.kind { ValueRow(kind, value: line.summary) }
                    }
                }
            }
            if failed {
                Button("Couldn’t read the rest. Try again") { failed = false }
            } else if !pages.finished {
                // Reaching the end of the list reads the next page. The ID changes with each page,
                // so it keeps going if a page was too short to fill the screen.
                ProgressView().frame(maxWidth: .infinity)
                    .id(pages.offset)
                    .onAppear { loadNext() }
            }
        }
        .navigationTitle(name)
        .onChange(of: DataRevision.shared.value) { pages = LiftHistoryPages() }
    }

    private func loadNext() {
        do { try pages.loadNext(key, in: context) } catch { failed = true }
    }
}
