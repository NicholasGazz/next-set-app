import SwiftUI
import SwiftData

/// Program days in the order Home follows, and the weekly schedule for training by weekday instead.
struct PlannerView: View {
    var body: some View { Rereadable { ProgramDays() } }
}

private struct ProgramDays: View {
    @Environment(\.readAgain) private var readAgain
    @Query(sort: \TrainingPlan.title) private var plans: [TrainingPlan]
    @Environment(\.modelContext) private var context
    @Query private var cycles: [ProgrammeCycle]
    @AppStorage(ProgrammeDayOrder.preferenceKey) private var dayOrder = ""
    @State private var adding = false
    @State private var editing: TrainingPlan?
    @State private var deloading: TrainingPlan?
    @State private var deloadPercent = 80
    @State private var deleting: TrainingPlan?
    @State private var confirmDelete = false
    @State private var failed = false
    @State private var removedIDs = Set<UUID>()

    private var ordered: [TrainingPlan] {
        ProgrammeDayOrder.ordered(plans.filter { !removedIDs.contains($0.id) }, preference: dayOrder)
    }

    var body: some View {
        let list = ordered
        let weekdays = Appearance.shared.custom.week.weekdays(Set(list.map(\.id)), calendar: TrainingWeek.calendar)
        let byWeekday = !weekdays.isEmpty
        ThemedList {
            if _plans.fetchError != nil {
                ReadFailure(what: "your program days", retry: readAgain).listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
            }
            Section {
                if list.isEmpty && _plans.fetchError == nil {
                    Text("Add the days you train, such as Push, Pull and Legs. Home then suggests them in order.")
                        .foregroundStyle(DashboardStyle.secondary)
                    Button("Add program day", systemImage: "plus") { adding = true }
                }
                ForEach(Array(list.enumerated()), id: \.element.id) { index, plan in
                    Button {
                        editing = plan
                    } label: {
                        row(plan, showsProgram: Set(list.map(\.programme)).count > 1)
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityIdentifier("planner.edit." + plan.title)
                    .contextMenu {
                        Button("Duplicate day", systemImage: "plus.square.on.square") { duplicate(plan) }
                        Button("Create deload day", systemImage: "arrow.down.to.line") {
                            deloadPercent = 80
                            deloading = plan
                        }
                        if index > 0 {
                            Button("Move up", systemImage: "arrow.up") { move(plan, past: list[index - 1]) }
                        }
                        if index + 1 < list.count {
                            Button("Move down", systemImage: "arrow.down") { move(plan, past: list[index + 1]) }
                        }
                        Button("Delete day", systemImage: "trash", role: .destructive) { askToDelete(plan) }
                    }
                }
                .onDelete { offsets in if let index = offsets.first { askToDelete(list[index]) } }
                .onMove { source, destination in
                    var updated = list
                    updated.move(fromOffsets: source, toOffset: destination)
                    dayOrder = ProgrammeDayOrder.preference(updated)
                }
            } footer: {
                if !list.isEmpty {
                    Note((byWeekday ? "Home suggests days from your weekly schedule, and lists them all in this order."
                                    : "Home suggests days in this order.")
                         + " Tap Edit to move or delete a day. Touch and hold one to duplicate it or make a deload copy.")
                }
            }
            if !list.isEmpty {
                Section {
                    NavigationLink { WeekScheduleView() } label: {
                        ValueRow("Weekly schedule", value: weekdays.isEmpty ? "Off" : "\(weekdays.count) \(weekdays.count == 1 ? "day" : "days") a week")
                    }
                    .accessibilityIdentifier("planner.week")
                } footer: {
                    Note("Choose which program day you do on each day of the week, such as Push on Monday and Legs on Wednesday and Friday.")
                }
            }
        }
        .navigationTitle("Program days")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button("Add program day", systemImage: "plus") { adding = true }.accessibilityIdentifier("planner.add")
                if !list.isEmpty { EditButton() }
            }
        }
        .sheet(isPresented: $adding) { PlanEditor(plan: nil) }
        .sheet(item: $editing) { PlanEditor(plan: $0) }
        .sheet(item: $deloading) { plan in
            NavigationStack {
                ThemedForm {
                    Section {
                        Stepper("Weight: \(deloadPercent)%", value: $deloadPercent, in: 40...95, step: 5)
                    } footer: {
                        Note("Makes a copy of this day with fewer sets and lighter weights. Its sets don’t change your usual targets.")
                    }
                    Section {
                        Button("Create deload day") {
                            duplicate(plan, deload: deloadPercent)
                            deloading = nil
                        }
                        .buttonStyle(DashboardAction())
                        .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                    }
                }
                .navigationTitle("Deload for \(plan.title)")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { deloading = nil } }
                }
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
            .presentationBackground(DashboardStyle.canvas)
        }
        .alert("Delete program day?", isPresented: $confirmDelete, presenting: deleting) { plan in
            Button("Delete \(plan.title)", role: .destructive) {
                let id = plan.id
                let remaining = ordered.filter { $0.id != id }
                do {
                    try ProgrammeDayOrder.remove(plan, from: cycles, context: context)
                    removedIDs.insert(id)
                    dayOrder = ProgrammeDayOrder.preference(remaining)
                    Appearance.shared.custom.dayStyles[id.uuidString] = nil
                    Appearance.shared.custom.week.remove(id)
                    deleting = nil
                    DataRevision.shared.bump()
                } catch { failed = true }
            }
            Button("Cancel", role: .cancel) { deleting = nil }
        } message: { _ in Text("Sets you already logged stay in Stats and records.") }
        .alert("Couldn’t change your program days", isPresented: $failed) { Button("OK") {} } message: { Text("Nothing was changed. Try again.") }
    }

    private func row(_ plan: TrainingPlan, showsProgram: Bool) -> some View {
        HStack(spacing: 12) {
            if Appearance.shared.custom.dayColours {
                let style = Appearance.shared.custom.style(for: plan)
                Image(systemName: style.icon).font(.title3.weight(.semibold)).foregroundStyle(style.shownColour)
                    .frame(width: 32).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(plan.title).font(.body.weight(.semibold))
                Text(summary(plan, showsProgram: showsProgram)).font(.footnote).foregroundStyle(DashboardStyle.secondary)
            }
            Spacer(minLength: 0)
            Chevron()
        }
        .frame(minHeight: 48)
        .foregroundStyle(.primary)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func askToDelete(_ plan: TrainingPlan) {
        deleting = plan
        confirmDelete = true
    }

    /// The program is named only when the days belong to more than one.
    private func summary(_ plan: TrainingPlan, showsProgram: Bool) -> String {
        guard let items = try? plan.items() else { return "Couldn’t read this day’s exercises" }
        let sets = items.reduce(0) { $0 + $1.sets }
        return [showsProgram ? plan.programme : "", "\(items.count) \(items.count == 1 ? "exercise" : "exercises")", "\(sets) \(sets == 1 ? "set" : "sets")"]
            .filter { !$0.isEmpty }.joined(separator: ", ")
    }

    private func move(_ plan: TrainingPlan, past neighbour: TrainingPlan) {
        var list = ordered
        guard let first = list.firstIndex(where: { $0.id == plan.id }),
              let second = list.firstIndex(where: { $0.id == neighbour.id }) else { return }
        list.swapAt(first, second)
        dayOrder = ProgrammeDayOrder.preference(list)
    }

    private func duplicate(_ plan: TrainingPlan, deload: Int? = nil) {
        do {
            let originals = try plan.items()
            let items = deload.map { ProgrammeEntry.deloadItems(originals, percent: $0) } ?? originals
            let copy = try TrainingPlan(title: plan.title + (deload == nil ? " (copy)" : " (deload)"),
                                        programme: plan.programme, weekday: 0, items: items)
            context.insert(copy)
            try context.save()
            if let style = Appearance.shared.custom.dayStyles[plan.id.uuidString] {
                Appearance.shared.custom.dayStyles[copy.id.uuidString] = style
            }
            if deload == nil { editing = copy }
        } catch { context.rollback(); failed = true }
    }
}

/// A program day: its name, tile colour and icon, and its exercises. Each exercise opens in its own sheet.
struct PlanEditor: View {
    let plan: TrainingPlan?
    var defaultProgramme = ""
    var onSaved: () -> Void = {}
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var programme = ""
    @State private var items: [PlanMovement] = []
    @State private var picking = false
    @State private var editingItem: PlanMovement?
    @State private var failed = false
    @State private var loaded = false
    @State private var style = DayStyle(colour: .grey, icon: "dumbbell.fill")
    @State private var styleEdited = false
    @State private var choosingStyle = false
    @State private var pickingColour = false
    @Environment(\.appAccent) private var accent

    /// What the title bar says. It stays put while the name is being typed.
    private var savedTitle: String { plan?.title ?? "" }

    private var shownStyle: Binding<DayStyle> {
        Binding {
            styleEdited ? style : (plan.flatMap { Appearance.shared.custom.dayStyles[$0.id.uuidString] } ?? DayStyle.automatic(for: title))
        } set: { value in
            style = value
            styleEdited = true
        }
    }

    private var invalid: Bool {
        !loaded || items.isEmpty
            || items.contains { $0.rule?.valid == false || (!$0.weight.isEmpty && LoggedSet(weight: $0.weight).kilograms == nil) }
            || title.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        NavigationStack {
            ThemedForm {
                dayFields
                exerciseList
            }
            // Always movable, so the handles are there without a separate mode.
            .environment(\.editMode, .constant(.active))
            .navigationTitle(plan == nil ? "New program day" : "Edit \(savedTitle)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save() }.disabled(invalid) }
            }
            .sheet(isPresented: $picking) {
                ExercisePicker { name, entry in
                    items.append(PlanMovement(name: name, catalogueID: entry?.id, metric: entry?.defaultMetric))
                }
            }
            .sheet(isPresented: $pickingColour) {
                let look = shownStyle.wrappedValue
                ColourPickerPage(note: "This training day.", hex: look.picked?.hex, start: look.colour.colour) { shownStyle.wrappedValue.pick($0) }
            }
            .sheet(item: $editingItem) { item in
                PlanItemEditor(item: item) { updated in
                    if let index = items.firstIndex(where: { $0.id == updated.id }) { items[index] = updated }
                }
            }
            .onAppear {
                guard !loaded else { return }
                do {
                    if let plan {
                        title = plan.title; programme = plan.programme; items = try plan.items()
                    } else { programme = defaultProgramme }
                    loaded = true
                } catch { failed = true }
            }
            .alert(loaded ? "Day not saved" : "Couldn’t read this day", isPresented: $failed) {
                Button("OK") { if !loaded { dismiss() } }
            } message: {
                Text(loaded ? "Try again. What you typed is still here." : "Nothing was changed. Close this and open it again.")
            }
        }
    }

    private var dayFields: some View {
        Section {
            HStack(spacing: 12) {
                if Appearance.shared.custom.dayColours {
                    let look = shownStyle.wrappedValue
                    Image(systemName: look.icon).font(.title3.weight(.semibold)).foregroundStyle(look.shownColour)
                        .frame(width: 46, height: 46)
                        .background(look.shownColour.opacity(0.18), in: RoundedRectangle(cornerRadius: DashboardStyle.radius(13)))
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 0) {
                    TextField("Name, e.g. Push A", text: $title).font(.title3.weight(.bold)).frame(minHeight: 34)
                        .accessibilityLabel("Day name").accessibilityIdentifier("plan.name")
                    TextField("Program, e.g. Push Pull Legs", text: $programme).font(.footnote).foregroundStyle(DashboardStyle.secondary)
                        .frame(minHeight: 34).accessibilityLabel("Program name")
                }
            }
            if Appearance.shared.custom.dayColours {
                Button {
                    choosingStyle.toggle()
                } label: {
                    HStack {
                        Text("Colour and icon").foregroundStyle(accent.accent)
                        Spacer()
                        Image(systemName: choosingStyle ? "chevron.up" : "chevron.down").font(.footnote.weight(.semibold))
                            .foregroundStyle(DashboardStyle.secondary).accessibilityHidden(true)
                    }
                    .frame(minHeight: 28).contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                .accessibilityValue(choosingStyle ? "Open" : "Closed")
                if choosingStyle { DayStyleEditor(style: shownStyle) { pickingColour = true } }
            }
        }
    }

    private var exerciseList: some View {
        Section {
            ForEach(items) { item in
                Button {
                    editingItem = item
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name).foregroundStyle(.primary)
                        Text(detail(item)).font(.footnote).foregroundStyle(DashboardStyle.secondary).numeric()
                    }
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                .accessibilityLabel("\(item.name), \(detail(item))")
                // iOS 26 reads the row's remove control first, so say what a tap does.
                .accessibilityHint("Changes its sets, reps, weight or progression")
            }
            .onDelete { items.remove(atOffsets: $0) }
            .onMove { items.move(fromOffsets: $0, toOffset: $1) }
            Button { picking = true } label: {
                Label("Add exercise", systemImage: "plus").fontWeight(.semibold).foregroundStyle(accent.accent).frame(minHeight: 32)
            }
            .buttonStyle(PressStyle())
        } header: {
            ListHeading("Exercises")
        } footer: {
            Note("Tap an exercise to change its sets, reps, weight or progression.")
        }
    }

    private func detail(_ item: PlanMovement) -> String {
        let load = item.weight.isEmpty ? "" : " at \(item.weight) \((item.metric ?? .load).loadLabel)"
        let range = item.lower == item.upper ? "\(item.lower)" : "\(item.lower)–\(item.upper)"
        var parts = ["\(item.sets) × \(range)\(item.metric == .timed ? " s" : "")" + load]
        if let rule = item.rule, rule.method != .manual { parts.append(rule.method.rawValue) }
        return parts.joined(separator: ", ")
    }

    private func save() {
        do {
            let id: UUID
            if let plan {
                try plan.replaceItems(items)
                plan.title = title
                plan.programme = programme
                id = plan.id
            } else {
                let created = try TrainingPlan(title: title, programme: programme, weekday: 0, items: items)
                context.insert(created)
                id = created.id
            }
            try context.save()
            if styleEdited { Appearance.shared.custom.dayStyles[id.uuidString] = style }
            DataRevision.shared.bump()
            onSaved()
            dismiss()
        } catch {
            context.rollback()
            failed = true
        }
    }
}

private struct PlanItemEditor: View {
    @State private var item: PlanMovement
    let save: (PlanMovement) -> Void
    @Environment(\.dismiss) private var dismiss

    init(item: PlanMovement, save: @escaping (PlanMovement) -> Void) {
        _item = State(initialValue: item)
        self.save = save
    }

    private var metric: ExerciseMetric { item.metric ?? .load }

    var body: some View {
        NavigationStack {
            ThemedForm {
                Section {
                    Picker("Tracking", selection: Binding(get: { metric }, set: { value in
                        item.metric = value
                        item.rule = nil
                        item.weight = ""
                    })) {
                        ForEach(ExerciseMetric.allCases) { Text($0.rawValue).tag($0) }
                    }
                    Stepper("Sets: \(item.sets)", value: $item.sets, in: 1...PlanMovement.maxSets)
                    Stepper("Minimum \(metric == .timed ? "seconds" : "reps"): \(item.lower)", value: $item.lower, in: 1...item.upper)
                    Stepper("Maximum \(metric == .timed ? "seconds" : "reps"): \(item.upper)", value: $item.upper, in: item.lower...Int.max)
                    if metric.usesLoad {
                        TextField("Planned \(metric.loadLabel)", text: $item.weight).keyboardType(.decimalPad)
                    }
                } footer: {
                    if metric.usesLoad {
                        Note(item.deloadPercent == nil
                             ? "Your starting weight. Once you've logged this exercise on this day, it opens at your last weights until you change this."
                             : "Deload sets open at this weight every time.")
                    }
                }
                Section(heading: "Coaching notes") {
                    TextField("Shown when you log this exercise", text: Binding(get: { item.notes ?? "" }, set: { item.notes = $0 }),
                              axis: .vertical)
                }
                ProgressionFields(rule: $item.rule, metric: metric)
            }
            .navigationTitle(item.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        save(item)
                        dismiss()
                    }
                    .disabled(item.rule?.valid == false || (!item.weight.isEmpty && LoggedSet(weight: item.weight).kilograms == nil))
                }
            }
        }
    }
}
