import SwiftUI
import SwiftData

private struct FieldID: Hashable {
    let set: UUID
    let load: Bool
}

/// The old set tracker, kept as a choice in Settings, Logging: type the sets, then save them together.
/// `DayLogView` is the usual one. History for each exercise comes from the set table, and saves
/// go through `TrainingRepository`, so the set table and Stats stay in step.
struct ClassicDayView: View {
    let plan: TrainingPlan
    @Environment(\.modelContext) private var context
    @Environment(\.appAccent) private var accent
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var exercises: [WorkoutExercise] = []
    @State private var baseline: [UUID: SetHistory] = [:]
    @State private var previousSession: [UUID: [LoggedSet]] = [:]
    /// Sets saved earlier in this workout. They stay in their rows as done.
    @State private var saved: [UUID: SavedExercise] = [:]
    /// Rows that have a saved set and are taking another one.
    @State private var reopened = Set<UUID>()
    @State private var initialEntries: [WorkoutExercise] = []
    @State private var movementIDs: [UUID] = []
    @State private var loaded = false
    @State private var loadedAt = Date.now
    /// The last change to workouts that this screen has taken in.
    @State private var revision = 0
    @State private var reloading = false
    @State private var editingPlan = false
    @State private var saveLoadsToPlan = false
    @State private var unreadable = false
    @State private var problem: (title: String, detail: String)?
    @State private var pendingDraft: Task<Void, Never>?
    @State private var sessionID = UUID()
    @State private var startedAt: Date?
    /// When the workout that the next save adds to began. Nil if the next save starts one.
    @State private var workoutDate: Date?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var historyToken = UUID()
    @FocusState private var focusedField: FieldID?

    private var custom: CustomSettings { Appearance.shared.custom }
    private var typing: Bool { focusedField != nil }
    private var entered: [LoggedSet] { exercises.flatMap(\.sets).filter { !$0.reps.isEmpty } }
    /// Every row here has fields, so all of them go onto separate lines with bigger text.
    private var stacked: Bool { textSize >= .xxLarge }

    /// The set that is lit: the one being typed, or the next that isn't filled in.
    private var litID: UUID? {
        if let focusedField { return focusedField.set }
        for exercise in exercises {
            for (row, set) in exercise.sets.enumerated() where !set.canComplete && doneSets(exercise, row: row).isEmpty { return set.id }
        }
        return nil
    }

    /// Every set of the day is saved.
    private var isFinished: Bool {
        exercises.contains { !$0.sets.isEmpty }
            && exercises.allSatisfy { exercise in exercise.sets.indices.allSatisfy { !doneSets(exercise, row: $0).isEmpty } }
    }

    private var fieldOrder: [FieldID] {
        var order: [FieldID] = []
        for exercise in exercises {
            for (row, set) in exercise.sets.enumerated() where doneSets(exercise, row: row).isEmpty {
                if exercise.mode.usesLoad { order.append(FieldID(set: set.id, load: true)) }
                order.append(FieldID(set: set.id, load: false))
            }
        }
        return order
    }

    /// Sets already saved in a row, unless another one is being entered there.
    private func doneSets(_ exercise: WorkoutExercise, row: Int) -> [LoggedSet] {
        guard exercise.sets.indices.contains(row) else { return [] }
        let entry = exercise.sets[row]
        guard entry.reps.isEmpty, !reopened.contains(entry.id) else { return [] }
        return saved[exercise.id]?.sets[row] ?? []
    }

    /// Says which workout the next save goes to. A recovered entry can belong to an earlier day.
    private var saveCaption: String {
        let adding = workoutDate != nil
        let date = workoutDate ?? startedAt ?? .now
        if Calendar.current.isDateInToday(date) {
            return adding ? "Adds to today's \(plan.title) workout" : "Starts today's \(plan.title) workout"
        }
        let day = date.formatted(.australian.day().month(.wide))
        return adding ? "Adds to your \(plan.title) workout from \(day)" : "Saves as your \(plan.title) workout from \(day)"
    }

    /// The exercises and the options under them.
    private func content(_ entered: [LoggedSet]) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: DashboardStyle.space(12)) {
                if unreadable { ReadFailure(what: "this training day") { loadEntries() } }
                ForEach($exercises) { $exercise in
                    exerciseCard($exercise)
                }
                if !entered.isEmpty && exercises.contains(where: { $0.mode.usesLoad && $0.isDeload != true }) {
                    Panel(inset: 12) {
                        Toggle("Use logged loads as planned loads", isOn: $saveLoadsToPlan).font(.subheadline)
                        Text("Next time opens at these weights either way. This also updates the program day, using the first working set of each exercise.")
                            .font(.footnote).foregroundStyle(DashboardStyle.secondary)
                    }
                }
                if workoutDate != nil && entered.isEmpty {
                    Button("Start a separate workout today") {
                        pendingDraft?.cancel()
                        DayEntryDraft.clear(plan.id)
                        loadEntries(separately: true)
                    }
                    .font(.subheadline)
                    .frame(minHeight: 44)
                }
                if loaded && exercises.isEmpty {
                    Panel { Text("Tap Edit day to add exercises.").foregroundStyle(DashboardStyle.secondary) }
                }
            }
            .padding(16)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(DashboardStyle.canvas)
    }

    var body: some View {
        let entered = self.entered
        let canSave = !entered.isEmpty && entered.allSatisfy(\.canComplete)
        let showSave = !typing && !entered.isEmpty
        content(entered)
        .navigationTitle(plan.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !typing && entered.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Edit day", systemImage: "slider.horizontal.3") { editingPlan = true }
                }
            }
            ToolbarItemGroup(placement: .keyboard) {
                if let field = focusedField, field.load {
                    let step = custom.weightStep
                    Button("− \(step.kilogramText)") { adjust(field.set, by: -step) }
                        .accessibilityLabel("Subtract \(step.kilogramText) kilograms")
                    Button("+ \(step.kilogramText)") { adjust(field.set, by: step) }
                        .accessibilityLabel("Add \(step.kilogramText) kilograms")
                }
                Spacer()
                Button("Next") { focusNext() }
                    .disabled(focusedField == fieldOrder.last)
                Button("Done") { focusedField = nil }.fontWeight(.semibold)
            }
        }
        .safeAreaInset(edge: .bottom) {
            if showSave {
                VStack(spacing: 8) {
                    Button {
                        save()
                    } label: {
                        Label("Save \(entered.count) \(entered.count == 1 ? "set" : "sets")", systemImage: "checkmark")
                    }
                    .buttonStyle(DashboardAction())
                    .disabled(!canSave)
                    .accessibilityIdentifier("day.save")
                    Text(saveCaption).font(.footnote).foregroundStyle(DashboardStyle.secondary)
                }
                .padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 6)
                .background(DashboardStyle.canvas)
            }
        }
        .sheet(isPresented: $editingPlan) {
            PlanEditor(plan: plan, onSaved: { loadEntries() })
        }
        .onChange(of: exercises) { scheduleDraft() }
        .onChange(of: saveLoadsToPlan) { scheduleDraft() }
        .onChange(of: scenePhase) { if scenePhase == .active { resume() } else { flushDraft() } }
        .onChange(of: DataRevision.shared.value) { _, value in takeIn(value) }
        .onChange(of: focusedField) { _, new in
            if new == nil { flushDraft() }
        }
        .onDisappear { flushDraft() }
        .task { if !loaded { loadEntries() } }
        .alert(problem?.title ?? "", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK") {}
        } message: { Text(problem?.detail ?? "") }
    }

    // MARK: Exercise cards

    private func exerciseCard(_ exercise: Binding<WorkoutExercise>) -> some View {
        let value = exercise.wrappedValue
        let prior = baseline[value.id] ?? SetHistory()
        let lit = litID
        return VStack(alignment: .leading, spacing: DashboardStyle.space(6)) {
            VStack(alignment: .leading, spacing: 3) {
                Text(value.name).font(.title3.weight(.bold)).accessibilityAddTraits(.isHeader)
                Text(value.prescription(sets: value.sets.count)).font(.footnote).foregroundStyle(DashboardStyle.secondary)
            }
            suggestion(exercise)
            VStack(spacing: 2) {
                ForEach(Array(exercise.sets.enumerated()), id: \.element.wrappedValue.id) { item in
                    setRow(exercise: value, index: item.offset, set: item.element, prior: prior,
                           lit: item.element.wrappedValue.id == lit)
                }
            }
            if let notes = saved[value.id]?.notes, !notes.isEmpty {
                Text("Saved note: " + notes.joined(separator: " · ")).font(.footnote).foregroundStyle(DashboardStyle.secondary)
            }
            TextField("Exercise notes", text: exercise.notes, axis: .vertical)
                .font(.subheadline)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .frame(minHeight: 44)
                .background(DashboardStyle.field, in: RoundedRectangle(cornerRadius: DashboardStyle.radius(11)))
        }
        .padding(DashboardStyle.space(16))
        .background(DashboardStyle.surface, in: RoundedRectangle(cornerRadius: DashboardStyle.radius(18)))
    }

    /// The target shown at the end of a set row, in the chosen style.
    private func targetText(_ exercise: WorkoutExercise, target: Int, last: LoggedSet?) -> (label: String, value: String)? {
        guard custom.showTarget else { return nil }
        switch custom.targetStyle {
        case .number:
            return ("Target", "\(target)")
        case .range:
            if let low = exercise.lowerReps, let high = exercise.upperReps { return ("Range", "\(low)–\(high)") }
            return ("Target", "\(target)")
        case .beat:
            if let reps = last.flatMap({ Int($0.reps) }) { return ("Beat", "\(reps + 1)") }
            return ("Target", "\(target)")
        }
    }

    @ViewBuilder
    private func setRow(exercise: WorkoutExercise, index: Int, set: Binding<LoggedSet>, prior: SetHistory, lit: Bool) -> some View {
        let done = doneSets(exercise, row: index)
        if done.isEmpty {
            entryRow(exercise: exercise, index: index, set: set, prior: prior, lit: lit)
        } else {
            doneRow(done, index: index, entry: set.wrappedValue.id)
        }
    }

    /// A set saved earlier in this workout. It stays in its row, and another can be logged there.
    private func doneRow(_ sets: [LoggedSet], index: Int, entry: UUID) -> some View {
        HStack(spacing: 0) {
            Menu {
                Button("Log another set here", systemImage: "plus") { reopened.insert(entry) }
            } label: {
                SetNumber(text: "\(index + 1)", lit: false, plain: true)
            }
            .buttonStyle(PressStyle())
            .accessibilityLabel("Options for set \(index + 1)")
            Text(sets.map(\.line).joined(separator: ", ")).font(.body.weight(.semibold)).numeric()
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .accessibilityLabel(sets.map(\.detail).joined(separator: ", "))
            SavedTick().accessibilityLabel("Set \(index + 1) saved")
        }
    }

    private func entryRow(exercise: WorkoutExercise, index: Int, set: Binding<LoggedSet>, prior: SetHistory, lit: Bool) -> some View {
        let value = set.wrappedValue
        let timed = exercise.mode == .timed
        let target = ProgrammeEntry.target(exercise, index: index, history: prior)
        let last = exercise.isDeload == true ? nil : prior.last[index]
        let best = exercise.isDeload == true ? nil : prior.best(for: index, entry: value)
        let shown = targetText(exercise, target: target, last: last)
        let unit = timed ? "seconds" : "reps"
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(spacing: 0))
        return VStack(alignment: .leading, spacing: 4) {
            layout {
                setMenu(set, reserve: exercise.rule?.method == .reserve || custom.showRIR) {
                    if stacked {
                        Text("Set \(index + 1)" + (shown.map { ", \($0.label.lowercased()) \($0.value) \(unit)" } ?? ""))
                            .font(.headline).foregroundStyle(Color.primary).numeric()
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                    } else {
                        SetNumber(text: value.kind == .working ? "\(index + 1)" : String(value.kind.rawValue.prefix(1)), lit: lit)
                    }
                }
                if exercise.mode.usesLoad {
                    SetField(text: set.weight, unit: lit && !stacked ? "" : "kg", label: exercise.mode.loadLabel, identifier: "day.load.\(index)",
                             placeholder: last?.weight ?? "–", keyboard: .decimalPad, id: FieldID(set: value.id, load: true),
                             focus: $focusedField, look: lit ? .lit : .quiet, stacked: stacked, hugs: !lit && !stacked) { EmptyView() }
                    if !stacked { Text("×").foregroundStyle(DashboardStyle.secondary).padding(.horizontal, 6).accessibilityHidden(true) }
                }
                SetField(text: set.reps, unit: stacked ? unit : timed ? "s" : "", label: timed ? "Seconds" : "Reps", identifier: "day.reps.\(index)",
                         placeholder: shown == nil ? last?.reps ?? "–" : stacked ? "–" : "", keyboard: .numberPad,
                         id: FieldID(set: value.id, load: false), focus: $focusedField, look: lit ? .lit : .quiet, stacked: stacked) {
                    if let shown, !stacked, !lit || value.reps.isEmpty {
                        TargetLabel(label: shown.label, value: shown.value, lit: lit)
                            .accessibilityIdentifier("day.target.\(index)")
                    }
                }
            }
            if let line = historyLine(last: lit ? last : nil, best: lit ? best : nil, entry: value, unit: timed ? " s" : "",
                                      saved: saved[exercise.id]?.sets[index] ?? []) {
                Text(line).font(.footnote).foregroundStyle(DashboardStyle.secondary).numeric().padding(.leading, stacked ? 0 : 44)
            }
        }
        .padding(.vertical, lit ? 8 : 0)
        .padding(.horizontal, 10)
        .background {
            RoundedRectangle(cornerRadius: DashboardStyle.radius(14)).fill(lit ? DashboardStyle.lit(accent) : Color.clear)
        }
        .padding(.horizontal, -10)
    }

    private func setMenu<Badge: View>(_ set: Binding<LoggedSet>, reserve: Bool, @ViewBuilder label: () -> Badge) -> some View {
        Menu {
            Picker("Set type", selection: set.kind) {
                ForEach(SetKind.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            if reserve {
                Picker("Reps in reserve", selection: set.rir) {
                    Text("Unrecorded").tag(nil as Int?)
                    ForEach(0...10, id: \.self) { Text($0.formatted()).tag(Optional($0)) }
                }
            }
        } label: {
            label()
        }
        .buttonStyle(PressStyle())
        .accessibilityHint(reserve ? "Set type and reps in reserve" : "Set type")
    }

    private func historyLine(last: LoggedSet?, best: Int?, entry: LoggedSet, unit: String,
                             saved: [LoggedSet] = []) -> String? {
        var parts: [String] = []
        if !saved.isEmpty { parts.append("Saved " + saved.map(\.shortSummary).joined(separator: ", ")) }
        if entry.kind != .working { parts.append(entry.kind.rawValue) }
        if custom.showRIR, let rir = entry.rir { parts.append("RIR \(rir)") }
        if custom.showLast, let last { parts.append("Last \(last.shortSummary)") }
        if custom.showBest, let best {
            if let kg = entry.kilograms {
                parts.append("Best at \(kg.kilogramText) kg: \(best)\(unit)")
            } else {
                parts.append("Best \(best)\(unit)")
            }
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    @ViewBuilder
    private func suggestion(_ exercise: Binding<WorkoutExercise>) -> some View {
        let value = exercise.wrappedValue
        if custom.suggestWeight, value.isDeload != true,
           let advice = Progression.suggestion(for: value, previous: previousSession[value.id] ?? [],
                                               formula: custom.formula) {
            let waiting = value.sets.indices.filter { value.sets[$0].reps.isEmpty && doneSets(value, row: $0).isEmpty }
            if let kg = advice.kg, waiting.contains(where: { value.sets[$0].kilograms != kg }) {
                Button {
                    for row in waiting where exercise.wrappedValue.sets.indices.contains(row) {
                        exercise.wrappedValue.sets[row].weight = kg.kilogramText
                    }
                } label: {
                    Label("Try \(kg.kilogramText) kg", systemImage: "arrow.up.right")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(accent.accent)
                        .frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                .accessibilityHint(advice.reason)
            } else if value.rule?.method == .reserve || value.rule?.method == .percentage {
                Text(advice.reason).font(.footnote).foregroundStyle(DashboardStyle.secondary)
            }
        }
    }

    // MARK: Entry helpers

    private func focusNext() {
        guard let current = focusedField else { return }
        if custom.nextSkipsWeight && !current.load {
            let reps = fieldOrder.filter { !$0.load }
            if let index = reps.firstIndex(of: current) {
                focusedField = index + 1 < reps.count ? reps[index + 1] : nil
                return
            }
        }
        let order = fieldOrder
        guard let index = order.firstIndex(of: current) else { return }
        focusedField = index + 1 < order.count ? order[index + 1] : nil
    }

    /// The − and + buttons above the keyboard for the weight being typed.
    private func adjust(_ id: UUID, by step: Double) {
        Haptic.tick()
        for e in exercises.indices {
            guard let s = exercises[e].sets.firstIndex(where: { $0.id == id }) else { continue }
            let next = max(0, (((exercises[e].sets[s].kilograms ?? 0) + step) * 1000).rounded() / 1000)
            exercises[e].sets[s].weight = next > 0 ? next.kilogramText : ""
            return
        }
    }

    // MARK: Loading, drafts and saving

    /// `separately` starts another workout, even if this day has already been logged today.
    private func loadEntries(separately: Bool = false) {
        reloading = true
        defer { reloading = false }
        do {
            let planned = try plan.items()
            var values = try plan.session().exercises()
            var draft = DayEntryDraft.read(for: plan.id)
            let today = try separately ? nil : SessionEntry.latest(for: plan.id, on: .now, in: context)
            var current = draft?.sessionID ?? today?.id ?? UUID()
            if let recovered = draft, let session = try SessionEntry.find(current, in: context) {
                let committed = Set(try session.exercises().flatMap { $0.sets.map(\.id) })
                let attempted = recovered.movements.values.flatMap(\.sets).filter(\.canComplete)
                if !attempted.isEmpty && attempted.allSatisfy({ committed.contains($0.id) }) {
                    DayEntryDraft.clear(plan.id)
                    draft = nil
                    current = today?.id ?? UUID()
                }
            }
            // The workout this day's sets are going into, if some have been saved already.
            let workout = try SessionEntry.find(current, in: context)
            let done = try workout.map { try SessionEntry.saved(in: $0, planID: plan.id) } ?? [:]

            // Recent workouts only, so the screen opens straight away. Best-at-load follows.
            let histories = try DayHistory.load(for: values, in: context, limit: DayHistory.firstViewLimit,
                                                excluding: current, on: plan.id)
            var started: [UUID: ExerciseMetric] = [:]
            for item in planned where item.deloadPercent == nil {
                started[item.id] = item.metric ?? .load
            }
            let lastHere = try SessionEntry.lastLogged(started, planID: plan.id, excluding: current, in: context)

            var targets: [UUID: SetHistory] = [:]
            var previous: [UUID: [LoggedSet]] = [:]
            var finished: [UUID: SavedExercise] = [:]
            for i in values.indices {
                if values[i].rule == nil { values[i].rule = ProgressionRule(method: .double) }
                let movement = histories[values[i].key]?[values[i].mode]
                let past = movement?.comparisons ?? SetHistory()
                targets[values[i].id] = past
                previous[values[i].id] = movement?.previous ?? []
                guard planned.indices.contains(i) else { continue }
                let item = planned[i]
                let planNote = values[i].notes
                var earlier = done[item.id]
                earlier?.notes.removeAll { $0 == planNote }
                finished[values[i].id] = earlier
                for row in values[i].sets.indices {
                    // Another set in a finished row opens at the weight just used there.
                    let used = earlier?.sets[row]?.last?.kilograms?.kilogramText
                    values[i].sets[row].weight = used
                        ?? ProgrammeEntry.openingWeight(item, row: row, lastHere: lastHere[item.id] ?? [:], past: past)
                }
            }
            initialEntries = values
            movementIDs = planned.map(\.id)
            sessionID = current
            workoutDate = workout?.startedAt
            startedAt = draft?.startedAt
            draft?.apply(to: &values, plan: planned)
            exercises = values
            baseline = targets
            previousSession = previous
            saved = finished
            reopened = Set(values.flatMap(\.sets).filter { !$0.reps.isEmpty }.map(\.id))
            saveLoadsToPlan = draft?.saveLoads ?? false
            revision = DataRevision.shared.value
            loadedAt = .now
            loaded = true
            unreadable = false
            loadFullHistory(values, excluding: current)
        } catch {
            unreadable = true
        }
    }

    /// Back in the app with no reps typed, so the workout hasn't started: a weight changed before
    /// the phone was put away doesn't set its time, and on a new day the rows start again.
    private func resume() {
        guard loaded, entered.isEmpty else { return }
        startedAt = nil
        if !Calendar.current.isDateInToday(loadedAt) { loadEntries() }
    }

    /// Workouts changed on another screen, such as an edit in the calendar. Typed sets are kept.
    private func takeIn(_ value: Int) {
        guard loaded, value != revision else { return }
        flushDraft()
        loadEntries()
    }

    /// Reads every past set for the day's exercises on a background context, then updates
    /// targets and best-at-load. A newer load makes an older result stale.
    private func loadFullHistory(_ values: [WorkoutExercise], excluding current: UUID) {
        let token = UUID()
        historyToken = token
        let container = context.container
        let day = plan.id
        let wanted = values.map { (id: $0.id, key: $0.key, mode: $0.mode) }
        Task {
            let full = try? await Task.detached(priority: .userInitiated) {
                try DayHistory.load(for: values, in: ModelContext(container), excluding: current, on: day)
            }.value
            guard let full, historyToken == token else { return }
            for item in wanted {
                let movement = full[item.key]?[item.mode]
                baseline[item.id] = movement?.comparisons ?? SetHistory()
                previousSession[item.id] = movement?.previous ?? []
            }
        }
    }

    private func scheduleDraft() {
        guard loaded, !reloading else { return }
        pendingDraft?.cancel()
        if startedAt == nil && (exercises != initialEntries || saveLoadsToPlan) {
            startedAt = .now
            persistDraft()
            return
        }
        pendingDraft = Task { @MainActor in
            do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
            persistDraft()
        }
    }

    private func flushDraft() {
        pendingDraft?.cancel()
        persistDraft()
    }

    private func persistDraft() {
        guard loaded, !reloading, movementIDs.count == exercises.count, initialEntries.count == exercises.count else { return }
        var changed: [UUID: WorkoutExercise] = [:]
        for i in exercises.indices where exercises[i] != initialEntries[i] {
            changed[movementIDs[i]] = exercises[i]
        }
        if changed.isEmpty && !saveLoadsToPlan {
            DayEntryDraft.clear(plan.id)
        } else {
            do {
                try DayEntryDraft(movements: changed, saveLoads: saveLoadsToPlan, sessionID: sessionID,
                                  startedAt: startedAt).store(for: plan.id)
            } catch { problem = ("Couldn’t keep what you typed", "Your iPhone may be out of space. Save your sets before you leave this screen.") }
        }
    }

    private func save() {
        let entered = self.entered
        guard !entered.isEmpty, entered.allSatisfy(\.canComplete) else { return }
        pendingDraft?.cancel()
        focusedField = nil
        let now = Date.now
        let start = startedAt ?? now
        let workout: WorkoutSession
        do {
            var movements: [UUID: WorkoutExercise] = [:]
            for (id, entry) in zip(movementIDs, exercises) { movements[id] = entry }
            // Kept until the save succeeds, so nothing is lost if it fails.
            try DayEntryDraft(movements: movements, saveLoads: saveLoadsToPlan, sessionID: sessionID,
                              startedAt: start).store(for: plan.id)
            workout = try TrainingRepository(context: context).saveDay(exercises, plan: plan, sessionID: sessionID,
                                                                       startedAt: start, now: now,
                                                                       saveLoadsToPlan: saveLoadsToPlan)
        } catch {
            problem = ("Sets not saved", "Try again. What you typed is still here.")
            return
        }
        DayEntryDraft.clear(plan.id)
        withAnimation(Motion.save(reduceMotion)) { keepSavedSets(in: workout) }
        let raised = !RaisedMax.sets(among: entered.map(\.id), in: context).isEmpty
        if isFinished || raised { Haptic.finish() } else { Haptic.tap() }
    }

    /// Sets just saved stay in their rows as done, and rows not reached yet keep their weights.
    private func keepSavedSets(in workout: WorkoutSession) {
        var rows = exercises
        for i in rows.indices where initialEntries.indices.contains(i) {
            var done = saved[rows[i].id] ?? SavedExercise()
            done.take(from: &rows[i], planNote: initialEntries[i].notes)
            saved[rows[i].id] = done
        }
        initialEntries = rows
        exercises = rows
        workoutDate = workout.startedAt
        startedAt = nil
        saveLoadsToPlan = false
        revision = DataRevision.shared.value
    }
}
