import SwiftUI
import SwiftData

/// A program day, on the tracker chosen in Settings, Logging.
struct ProgrammeDayView: View {
    let plan: TrainingPlan

    var body: some View {
        if Appearance.shared.custom.oldTracker {
            ClassicDayView(plan: plan)
        } else {
            DayLogView(plan: plan)
        }
    }
}

/// Logging one program day a set at a time. `DaySheet` holds what is on screen, and every tick,
/// correction and deletion is saved through `TrainingRepository` straight away.
struct DayLogView: View {
    let plan: TrainingPlan

    private struct FieldID: Hashable {
        let set: UUID
        let load: Bool
    }

    private struct Correction {
        let row: UUID
        var weight: String
        var reps: String
    }

    private struct Problem {
        let title: String
        var detail = "Try again. What you typed is still here."
    }

    /// The last change, and what puts it back. It goes at the next change.
    private struct Undo {
        let text: String
        let sheet: DaySheet
        var workout: WorkoutCopy?
        var movements: Data?
    }

    /// Opens the exercise library. `card` is the exercise being swapped, or nil to add one.
    private struct Picking: Identifiable {
        let id = UUID()
        var card: DayCard?
    }

    private struct Chosen {
        let name: String
        let entry: CatalogueEntry?
        let card: DayCard?
    }

    @Environment(\.modelContext) private var context
    @Environment(\.appAccent) private var accent
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var sheet = DaySheet()
    @State private var loaded = false
    /// The day couldn't be read. Said on the screen, so it never looks like a day with nothing in it.
    @State private var unreadable = false
    @State private var loadedAt = Date.now
    /// The last change to workouts that this screen has taken in.
    @State private var revision = 0
    @State private var historyToken = UUID()
    @State private var pendingDraft: Task<Void, Never>?
    @State private var correction: Correction?
    @State private var undo: Undo?
    /// Saved sets that raised a 1RM, and still hold it.
    @State private var raised: Set<UUID> = []
    /// The row whose tick was tapped before it was filled in.
    @State private var hint: UUID?
    @State private var editingPlan = false
    @State private var picking: Picking?
    @State private var chosen: Chosen?
    @State private var choosing = false
    @State private var problem: Problem?
    /// How often each field has been shaken for being empty when its set was ticked.
    @State private var nudges: [FieldID: Int] = [:]
    /// The exercise to bring into view, once the one before it is finished.
    @State private var upcoming: UUID?
    @Namespace private var light
    /// The set to do now, if it isn't simply the next one.
    @State private var active: UUID?
    /// Exercises whose finished sets are listed one by one at the accessibility text sizes.
    @State private var opened: Set<UUID> = []
    /// The exercise whose empty note is open.
    @State private var noting: UUID?
    @FocusState private var focused: FieldID?
    @FocusState private var focusedNote: UUID?

    /// The field being typed in, if it is still on the screen. When a set is saved or corrected, its field goes
    /// at the same moment as the keyboard, and iOS can go on naming it as focused.
    private var openField: FieldID? {
        focused.flatMap { field in sheet.row(field.set).map { !$0.saved || correction?.row == field.set } == true ? field : nil }
    }
    private var typing: Bool { openField != nil || focusedNote != nil }
    private var custom: CustomSettings { Appearance.shared.custom }
    private var repository: TrainingRepository { TrainingRepository(context: context) }

    var body: some View {
        screen
            .onChange(of: choosing) { _, showing in if !showing { chosen = nil } }
            .onChange(of: sheet.cards) { scheduleDraft() }
            .onChange(of: scenePhase) { if scenePhase == .active { resume() } else { leave() } }
            .onChange(of: DataRevision.shared.value) { _, value in takeIn(value) }
            .onChange(of: focused) { old, new in
                if new == nil { flushDraft() }
                // The light stays on the set that was being typed.
                if let set = new?.set ?? old?.set, sheet.row(set)?.saved == false { active = set }
            }
            .onChange(of: focusedNote) { saveNotes() }
            .onDisappear { leave() }
            .task { if !loaded { load() } }
            .alert(problem?.title ?? "", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                Button("OK") {}
            } message: { Text(problem?.detail ?? "") }
    }

    /// The screen with its bars and sheets. `body` adds what reacts to changes.
    private var screen: some View {
        content
            .solidTitleArea()
            .navigationTitle(plan.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 0) {
                        Text(plan.title).font(.headline)
                        if sheet.isFinished {
                            AllSaved(count: sheet.rows.count).font(.caption)
                        } else if !sheet.cards.isEmpty {
                            Text(status).font(.caption).foregroundStyle(DashboardStyle.secondary).numeric()
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isHeader)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if typing {
                        Button("Done") {
                            focused = nil
                            focusedNote = nil
                        }
                        .fontWeight(.semibold)
                    } else {
                        Button("Edit day", systemImage: "slider.horizontal.3") {
                            flushDraft()
                            editingPlan = true
                        }
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 0) { bottomBar }
                    .animation(Motion.bar(reduceMotion), value: undo?.text)
            }
            .sheet(isPresented: $editingPlan) {
                PlanEditor(plan: plan, onSaved: {
                    undo = nil
                    load()
                })
            }
            .sheet(item: $picking, onDismiss: { choosing = chosen != nil }) { request in
                ExercisePicker { name, entry in chosen = Chosen(name: name, entry: entry, card: request.card) }
            }
            .confirmationDialog(choiceTitle, isPresented: $choosing, titleVisibility: .visible, presenting: chosen) { choice in
                Button("Today only") { place(choice, inProgram: false) }
                Button("Today and in the program") { place(choice, inProgram: true) }
                Button("Cancel", role: .cancel) {}
            } message: { choice in
                Text(choiceMessage(choice))
            }
    }

    private var content: some View {
        ScrollViewReader { place in
            page.onChange(of: upcoming) {
                guard let upcoming else { return }
                withAnimation(Motion.period(reduceMotion)) { place.scrollTo(upcoming) }
                self.upcoming = nil
            }
        }
    }

    private var page: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: DashboardStyle.space(12)) {
                if let otherDay {
                    Label("These sets go to \(otherDay)", systemImage: "calendar")
                        .font(.footnote.weight(.medium)).foregroundStyle(DashboardStyle.caution).padding(.horizontal, 4)
                }
                if unreadable { ReadFailure(what: "this training day") { load() } }
                if loaded && sheet.cards.isEmpty {
                    EmptyScreen(icon: "list.bullet", title: "No exercises yet", detail: "Add one here for today, or tap the sliders above to plan the day.") {}
                }
                ForEach(sheet.cards) { card in exerciseCard(card) }
                if loaded {
                    Button {
                        focused = nil
                        focusedNote = nil
                        picking = Picking()
                    } label: {
                        Label("Add exercise", systemImage: "plus")
                    }
                    .buttonStyle(DashboardAction(primary: false))
                    .accessibilityIdentifier("day.addExercise")
                }
                if sheet.workoutDate != nil && !sheet.hasTypedReps {
                    Button("Start a separate workout today") { startSeparately() }
                        .font(.subheadline)
                        .frame(minHeight: 44)
                }
            }
            .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 16)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(DashboardStyle.canvas)
    }

    private var status: String {
        let rows = sheet.rows
        return "\(rows.filter(\.saved).count) of \(rows.count) sets saved"
    }

    /// The day these sets belong to, when it isn't today.
    private var otherDay: String? {
        guard let date = sheet.workoutDate ?? sheet.startedAt, !Calendar.current.isDateInToday(date) else { return nil }
        return date.formatted(.australian.weekday(.wide).day().month(.wide))
    }

    /// The set that is lit: the one being typed or corrected, the one chosen, or the next to do.
    private var litID: UUID? {
        if let correction { return correction.row }
        if let openField { return openField.set }
        let rows = sheet.rows
        if let active, rows.contains(where: { $0.id == active && !$0.saved }) { return active }
        // Carries on from the last set saved, so an exercise done out of order isn't lost.
        let last = rows.filter(\.saved).max { ($0.set.completedAt ?? .distantPast) < ($1.set.completedAt ?? .distantPast) }
        return last.flatMap { sheet.next(after: $0.id)?.id } ?? rows.first { !$0.saved }?.id
    }

    // MARK: Bars

    /// Sits on the keyboard while a set is typed. Weights move by a step. Reps save in one tap.
    @ViewBuilder
    private var bottomBar: some View {
        if let field = openField {
            keyBar(field)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(.bar)
        } else if focusedNote == nil {
            if let undo {
                ActionBar(text: undo.text, action: "Undo", identifier: "day.undo", dismiss: { self.undo = nil }) { performUndo(undo) }
            } else if !sheet.waiting.isEmpty {
                let count = sheet.waiting.count
                ActionBar(text: "\(count) \(count == 1 ? "set is" : "sets are") typed but not saved",
                          action: count == 1 ? "Save it" : "Save them", identifier: "day.saveWaiting") {
                    save(sheet.waiting.map(\.id))
                }
            }
        }
    }

    /// One line, or the reps over Save set at the accessibility text sizes.
    private func keyBar(_ field: FieldID) -> some View {
        AdaptiveRow(spacing: 8) {
            if field.load {
                let step = custom.weightStep
                HStack(spacing: 8) {
                    keyButton("−\(step.kilogramText)", label: "Subtract \(step.kilogramText) kilograms") { adjust(field.set, by: -step) }
                    keyButton("+\(step.kilogramText)", label: "Add \(step.kilogramText) kilograms") { adjust(field.set, by: step) }
                }
                .frame(maxWidth: .infinity)
                keyButton("Next", label: "Next, reps") { focused = FieldID(set: field.set, load: false) }
                    .frame(maxWidth: textSize.isAccessibilitySize ? .infinity : 110)
            } else if correction?.row == field.set {
                keyButton("Update", label: "Update", filled: true) { applyCorrection() }
                    .disabled(!canSave(field.set))
                    .accessibilityIdentifier("day.saveSet")
            } else {
                // The filled button is always the target, so it is in the same place for every set.
                HStack(spacing: 8) {
                    ForEach(quickReps(field.set), id: \.reps) { quick in
                        keyButton("\(quick.reps)", caption: quick.caption, label: "Save \(quick.reps) \(quick.unit)",
                                  filled: quick.isTarget) { saveQuick(field.set, reps: quick.reps) }
                            .accessibilityIdentifier(quick.isTarget ? "day.quickTarget" : "day.quick.\(quick.reps)")
                    }
                }
                .frame(maxWidth: .infinity)
                keyButton("Save set", label: "Save set") { save([field.set], onward: true) }
                    .disabled(!canSave(field.set))
                    .frame(maxWidth: textSize.isAccessibilitySize ? .infinity : 110)
                    .accessibilityIdentifier("day.saveSet")
            }
        }
        // The keyboard under it doesn't grow with the text setting, and the two have to fit above the set.
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }

    private func keyButton(_ title: String, caption: String? = nil, label: String, filled: Bool = false,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 0) {
                Text(title).font(.callout.weight(.semibold)).numeric()
                if let caption { Text(caption).font(.caption2.weight(.medium)) }
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .foregroundStyle(filled ? accent.ink : accent.accent)
            .background(filled ? accent.fill : DashboardStyle.field, in: RoundedRectangle(cornerRadius: DashboardStyle.radius(12)))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(label)
    }

    private struct QuickReps {
        let reps: Int
        let caption: String
        let unit: String
        let isTarget: Bool
    }

    /// The target and one either side of it, or five seconds for a timed hold.
    private func quickReps(_ id: UUID) -> [QuickReps] {
        guard let card = sheet.card(holding: id), let row = sheet.row(id) else { return [] }
        let timed = card.movement.mode == .timed
        let target = ProgrammeEntry.target(card.movement, slot: row.slot, entry: row.set, history: sheet.history[card.id] ?? SetHistory())
        let unit = timed ? "seconds" : "reps"
        return [-1, 0, 1].map { target + $0 * (timed ? 5 : 1) }.filter { $0 > 0 }.map { reps in
            let isTarget = reps == target
            return QuickReps(reps: reps, caption: isTarget && custom.showTarget ? "target" : timed ? "s" : "reps", unit: unit, isTarget: isTarget)
        }
    }

    private func saveQuick(_ id: UUID, reps count: Int) {
        reps(id).wrappedValue = String(count)
        guard let set = sheet.row(id)?.set else { return }
        guard set.canComplete else { return pointOut(id, load: true) }
        save([id], onward: true)
    }

    // MARK: Exercise cards

    private func exerciseCard(_ card: DayCard) -> some View {
        let lit = litID
        return VStack(alignment: .leading, spacing: DashboardStyle.space(6)) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(card.movement.name).font(.title3.weight(.bold)).accessibilityAddTraits(.isHeader)
                    ZStack(alignment: .topLeading) {
                        if card.isFinished {
                            AllSaved(count: card.rows.count)
                                .transition(reduceMotion ? .opacity : .scale(scale: 0.8, anchor: .leading).combined(with: .opacity))
                        } else {
                            Text(prescription(card)).foregroundStyle(DashboardStyle.secondary).transition(.opacity)
                        }
                    }
                    .font(.footnote)
                    if let origin = card.origin {
                        Text(origin).font(.footnote.weight(.medium)).foregroundStyle(accent.accent)
                    }
                }
                Spacer(minLength: 4)
                if !card.ended { exerciseMenu(card) }
            }
            suggestion(card)
            VStack(spacing: 2) {
                ForEach(shownRows(card)) { shown in
                    if shown.saved.isEmpty {
                        setRow(card, shown.row, index: shown.index, lit: shown.row.id == lit)
                    } else {
                        savedTogether(card, shown.saved)
                    }
                }
            }
            if !card.ended || !card.movement.notes.isEmpty { cardFooter(card) }
        }
        .padding(DashboardStyle.space(16))
        .background(DashboardStyle.surface, in: RoundedRectangle(cornerRadius: DashboardStyle.radius(18)))
    }

    @ViewBuilder
    private func cardFooter(_ card: DayCard) -> some View {
        let noted = !card.movement.notes.isEmpty || noting == card.id
        if noted {
            TextField("Note", text: note(card.id), axis: .vertical)
                .focused($focusedNote, equals: card.id)
                .font(.subheadline)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .frame(minHeight: 44)
                .background(DashboardStyle.field, in: RoundedRectangle(cornerRadius: DashboardStyle.radius(11)))
                .accessibilityLabel("Note for \(card.movement.name)")
        }
        if !card.ended {
            let extra = card.rows.last { card.isExtra($0) && !$0.saved }
            // Side by side, or stacked when the text is too large for that.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: extra == nil ? 20 : 14) { footerButtons(card, extra: extra, noted: noted) }
                VStack(alignment: .leading, spacing: 0) { footerButtons(card, extra: extra, noted: noted) }
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(accent.accent)
            .buttonStyle(PressStyle())
        }
    }

    @ViewBuilder
    private func footerButtons(_ card: DayCard, extra: DayRow?, noted: Bool) -> some View {
        Button {
            undo = nil
            withAnimation(Motion.save(reduceMotion)) { sheet.addRow(to: card.id) }
        } label: {
            Label("Add set", systemImage: "plus").frame(minHeight: 44).contentShape(Rectangle())
        }
        .accessibilityLabel("Add set to \(card.movement.name)")
        .accessibilityIdentifier("day.addSet")
        if let extra {
            Button { remove(extra) } label: {
                Label("Remove set", systemImage: "minus").frame(minHeight: 44).contentShape(Rectangle())
            }
            .foregroundStyle(DashboardStyle.destructive)
            .accessibilityLabel("Remove the extra set from \(card.movement.name)")
            .accessibilityIdentifier("day.removeSet")
        }
        if !noted {
            Button {
                noting = card.id
                // The field has to be on screen before it can take the keyboard.
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(60))
                    focusedNote = card.id
                }
            } label: {
                Label("Add note", systemImage: "square.and.pencil").frame(minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("Add note to \(card.movement.name)")
            .accessibilityIdentifier("day.addNote")
        }
    }

    private func prescription(_ card: DayCard) -> String {
        if card.ended { return "Swapped after set \(card.rows.count)" }
        return card.movement.prescription(sets: card.planned == 0 ? card.rows.count : card.planned)
    }

    private func exerciseMenu(_ card: DayCard) -> some View {
        Menu {
            Button("Swap exercise", systemImage: "arrow.left.arrow.right") {
                focused = nil
                focusedNote = nil
                picking = Picking(card: card)
            }
            if let kg = sheet.newPlannedWeight(for: card) {
                Button("Set planned weight to \(kg.kilogramText) kg", systemImage: "scalemass") { setPlannedWeight(kg, for: card) }
            }
            if !card.inProgram && card.planned > 0 {
                Button(card.movement.replacesMovementID == nil ? "Add to the program too" : "Swap in the program too",
                       systemImage: "calendar.badge.plus") { addToProgram(card) }
                if card.savedRows.isEmpty {
                    Button(card.movement.replacesName.map { "Go back to \($0)" } ?? "Remove from today",
                           systemImage: "arrow.uturn.backward") { remove(card) }
                }
            }
        } label: {
            Image(systemName: "ellipsis").font(.title3).foregroundStyle(DashboardStyle.secondary)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .padding(.top, -10).padding(.trailing, -10)
        .accessibilityLabel("Options for \(card.movement.name)")
        .accessibilityIdentifier("day.exerciseMenu")
    }

    @ViewBuilder
    private func suggestion(_ card: DayCard) -> some View {
        if custom.suggestWeight, !card.ended, card.movement.isDeload != true,
           let advice = Progression.suggestion(for: card.movement, previous: sheet.previous[card.id] ?? [],
                                               formula: custom.formula) {
            let open = card.rows.filter { !$0.saved && $0.set.reps.isEmpty }
            if let kg = advice.kg, open.contains(where: { $0.set.kilograms != kg }) {
                Button {
                    undo = nil
                    for row in open { sheet.edit(row.id) { $0.weight = kg.kilogramText } }
                } label: {
                    Label("Try \(kg.kilogramText) kg", systemImage: "arrow.up.right")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(accent.accent)
                        .frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                .accessibilityHint(advice.reason)
            } else if card.movement.rule?.method == .reserve || card.movement.rule?.method == .percentage {
                Text(advice.reason).font(.footnote).foregroundStyle(DashboardStyle.secondary)
            }
        }
    }

    // MARK: Set rows

    /// A row on the card, or a run of finished sets shown as one line.
    private struct ShownRow: Identifiable {
        let index: Int
        let row: DayRow
        var saved: [Int] = []
        var id: UUID { row.id }
    }

    /// At the accessibility text sizes, finished sets next to each other share one line until it's tapped.
    private func shownRows(_ card: DayCard) -> [ShownRow] {
        var result: [ShownRow] = []
        let together = textSize.isAccessibilitySize && !card.ended && !opened.contains(card.id)
            && !card.rows.contains { $0.id == correction?.row }
        for (index, row) in card.rows.enumerated() {
            if together && row.saved {
                if let last = result.last, !last.saved.isEmpty {
                    result[result.count - 1].saved.append(index)
                } else {
                    result.append(ShownRow(index: index, row: row, saved: [index]))
                }
            } else {
                result.append(ShownRow(index: index, row: row))
            }
        }
        return result
    }

    private func savedTogether(_ card: DayCard, _ indexes: [Int]) -> some View {
        Button {
            withAnimation(Motion.save(reduceMotion)) { _ = opened.insert(card.id) }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(DashboardStyle.highlightColour)
                Text(Self.savedText(indexes)).foregroundStyle(Color.primary)
                Spacer(minLength: 0)
            }
            .font(.body.weight(.semibold))
            .frame(minHeight: 44).contentShape(Rectangle())
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(PressStyle())
        .accessibilityHint("Lists these sets, to correct or delete one")
        .accessibilityIdentifier("day.savedTogether")
    }

    /// "Set 1 saved", "1 and 2 saved" or "1 to 4 saved".
    static func savedText(_ indexes: [Int]) -> String {
        guard let first = indexes.first, let last = indexes.last else { return "" }
        if first == last { return "Set \(first + 1) saved" }
        return "\(first + 1) \(last == first + 1 ? "and" : "to") \(last + 1) saved"
    }

    /// Bigger text puts each part of a set on its own line, so nothing is squeezed.
    private func stacks(_ lit: Bool) -> Bool { textSize.isAccessibilitySize || (lit && textSize >= .xxLarge) }

    /// A later set at the accessibility text sizes. Tapping it lights it, ready to type.
    private func laterRow(_ card: DayCard, _ row: DayRow, index: Int) -> some View {
        Button {
            withAnimation(Motion.save(reduceMotion)) { active = row.id }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text("Set \(index + 1)").font(.body.weight(.semibold)).foregroundStyle(Color.primary)
                let weight = row.set.kilograms.map { "\($0.kilogramText) kg" }
                let aim = target(card, row, last: sheet.history[card.id]?.last[row.slot]).map { "\($0.label.lowercased()) \($0.value)" }
                let typed = row.set.reps.isEmpty ? aim : "\(row.set.reps) typed, not saved"
                Text([weight, typed].compactMap { $0 }.joined(separator: ", ")).font(.body).foregroundStyle(DashboardStyle.secondary).numeric()
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(PressStyle())
        .accessibilityHint("Opens this set to type it")
        .accessibilityIdentifier("day.later.\(index)")
    }

    /// A saved set is one line with a tick. The set to do now is lit, with its weight and reps ready to
    /// type and what was lifted before. Later sets stay quiet, but can be typed in straight away.
    @ViewBuilder
    private func setRow(_ card: DayCard, _ row: DayRow, index: Int, lit: Bool) -> some View {
        if textSize.isAccessibilitySize && !row.saved && !lit {
            laterRow(card, row, index: index)
        } else {
            openRow(card, row, index: index, lit: lit)
        }
    }

    private func openRow(_ card: DayCard, _ row: DayRow, index: Int, lit: Bool) -> some View {
        let correcting = correction?.row == row.id
        // A saved set is short enough to stay on one line at any size.
        let stacked = stacks(lit) && (!row.saved || correcting)
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(spacing: 0))
        return VStack(alignment: .leading, spacing: 4) {
            layout {
                setMenu(card, row, index: index, lit: lit, stacked: stacked)
                if row.saved && !correcting {
                    savedSummary(row, index: index).transition(.fading)
                } else {
                    fields(card, row, index: index, lit: lit, correcting: correcting).transition(.fading)
                }
                if !correcting {
                    if stacked && !row.saved {
                        // While reps are typed, the filled button is the target above the keyboard.
                        Button("Save set") { tapTick(row) }
                            .buttonStyle(DashboardAction(primary: openField?.load != false))
                            .accessibilityIdentifier("day.tick.\(index)")
                    } else {
                        // The same view before and after saving, so the tick can draw itself.
                        tick(row, index: index, lit: lit)
                    }
                }
            }
            if correcting { correctionButtons(row).transition(.fading) }
            if hint == row.id && !row.set.canComplete {
                Text(needsWeight(row.set) ? "Type the weight first" : "Type the reps first")
                    .font(.footnote.weight(.semibold)).foregroundStyle(DashboardStyle.caution).padding(.leading, stacked ? 0 : 44)
            }
            if row.saved && !correcting && raised.contains(row.id) {
                Label("New 1RM", systemImage: "trophy.fill").font(.footnote.weight(.semibold))
                    .foregroundStyle(DashboardStyle.highlightColour).padding(.leading, stacked ? 0 : 44)
                    .accessibilityIdentifier("day.newMax.\(index)")
                    .transition(.fading)
            }
            if let line = historyLine(card, row, lit: lit && !row.saved) {
                Text(line).font(.footnote).foregroundStyle(DashboardStyle.secondary).numeric().padding(.leading, stacked ? 0 : 44)
            }
        }
        .padding(.vertical, lit ? 8 : 0)
        .padding(.horizontal, 10)
        .background {
            // Slides to the next set on the same card, and fades from one card to another.
            if lit {
                RoundedRectangle(cornerRadius: DashboardStyle.radius(14)).fill(DashboardStyle.lit(accent))
                    .matchedGeometryEffect(id: reduceMotion ? row.id : card.id, in: light)
                    .allowsHitTesting(false)
            }
        }
        .padding(.horizontal, -10)
        // The set the light leaves slides its own copy along until the animation ends. From a later set, that would
        // lie over the fields here, hiding them and catching taps meant for them.
        .zIndex(lit ? 1 : 0)
    }

    private func savedSummary(_ row: DayRow, index: Int) -> some View {
        Button {
            startCorrection(row)
        } label: {
            Text(row.set.line).font(.body.weight(.semibold)).numeric().multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(row.set.detail)
        .accessibilityHint("Correct or delete set \(index + 1)")
        .accessibilityIdentifier("day.saved.\(index)")
    }

    @ViewBuilder
    private func fields(_ card: DayCard, _ row: DayRow, index: Int, lit: Bool, correcting: Bool) -> some View {
        let last = card.movement.isDeload == true ? nil : sheet.history[card.id]?.last[row.slot]
        let timed = card.movement.mode == .timed
        let shown = correcting ? nil : target(card, row, last: last)
        let stacked = stacks(lit)
        if card.movement.mode.usesLoad {
            // The heading says it's kilograms, and what kind, so a lit field has room for "102.5".
            field(weight(row.id), unit: lit && !stacked ? "" : "kg", label: card.movement.mode.loadLabel, identifier: "day.load.\(index)", placeholder: last?.weight ?? "–",
                  keyboard: .decimalPad, id: FieldID(set: row.id, load: true), lit: lit, stacked: stacked) { EmptyView() }
                .modifier(Nudge(count: nudges[FieldID(set: row.id, load: true)] ?? 0))
            if !stacked { Text("×").foregroundStyle(DashboardStyle.secondary).padding(.horizontal, 6).accessibilityHidden(true) }
        }
        field(reps(row.id), unit: stacked ? (timed ? "seconds" : "reps") : timed ? "s" : lit && shown == nil ? "reps" : "", label: timed ? "Seconds" : "Reps", identifier: "day.reps.\(index)",
              placeholder: shown == nil ? last?.reps ?? "–" : stacked ? "–" : "", keyboard: .numberPad,
              id: FieldID(set: row.id, load: false), lit: lit, stacked: stacked) {
            if let shown, !stacked, !lit || row.set.reps.isEmpty {
                TargetLabel(label: shown.label, value: shown.value, lit: lit)
                    .accessibilityIdentifier("day.target.\(index)")
            }
        }
        .modifier(Nudge(count: nudges[FieldID(set: row.id, load: false)] ?? 0))
    }

    private func field<Trailing: View>(_ text: Binding<String>, unit: String, label: String, identifier: String, placeholder: String,
                                       keyboard: UIKeyboardType, id: FieldID, lit: Bool, stacked: Bool,
                                       @ViewBuilder trailing: () -> Trailing) -> some View {
        // A quiet weight sits next to its ×, and the reps take the room that's left.
        SetField(text: text, unit: unit, label: label, identifier: identifier, placeholder: placeholder, keyboard: keyboard, id: id,
                 focus: $focused, look: lit ? .lit : .quiet, stacked: stacked, hugs: !lit && id.load, trailing: trailing)
    }

    private func tick(_ row: DayRow, index: Int, lit: Bool) -> some View {
        Button {
            tapTick(row)
        } label: {
            SetTick(saved: row.saved, ready: row.set.canComplete, lit: lit)
                .frame(width: 44, height: 44, alignment: .trailing)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(row.saved ? "Set \(index + 1) saved" : "Save set \(index + 1)")
        .accessibilityHint(row.saved ? "Opens it to correct or delete" : "")
        .accessibilityIdentifier("day.tick.\(index)")
    }

    private func correctionButtons(_ row: DayRow) -> some View {
        // One filled button: this one, until the keyboard brings up its own.
        let filled = openField?.set != row.id
        return AdaptiveRow(spacing: 8, alignment: .center) {
            Button("Delete set", systemImage: "trash", role: .destructive) { delete(row) }
                .foregroundStyle(DashboardStyle.destructive).frame(minHeight: 44)
                .accessibilityIdentifier("day.deleteSet")
            FillingSpace()
            Button("Cancel") { endCorrection() }
                .padding(.horizontal, 12).frame(minHeight: 44)
                .background(DashboardStyle.field, in: RoundedRectangle(cornerRadius: DashboardStyle.radius(11)))
            Button("Update") { applyCorrection() }
                .padding(.horizontal, 12).frame(minHeight: 44)
                .foregroundStyle(filled ? accent.ink : accent.accent)
                .background(filled ? accent.fill : DashboardStyle.field, in: RoundedRectangle(cornerRadius: DashboardStyle.radius(11)))
                .opacity(canSave(row.id) ? 1 : 0.45)
                .disabled(!canSave(row.id))
                .accessibilityIdentifier("day.updateSet")
        }
        .font(.subheadline.weight(.semibold))
        .buttonStyle(PressStyle())
        .frame(minHeight: 44)
        .padding(.leading, 4)
    }

    /// The set's number, with its type and reps in reserve behind it.
    private func setMenu(_ card: DayCard, _ row: DayRow, index: Int, lit: Bool, stacked: Bool) -> some View {
        let reserve = card.movement.rule?.method == .reserve || custom.showRIR
        return Menu {
            Picker("Set type", selection: Binding(get: { row.set.kind }, set: { kind in alter(row) { $0.kind = kind } })) {
                ForEach(SetKind.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            if reserve {
                Picker("Reps in reserve", selection: Binding(get: { row.set.rir }, set: { rir in alter(row) { $0.rir = rir } })) {
                    Text("Unrecorded").tag(nil as Int?)
                    ForEach(0...10, id: \.self) { Text($0.formatted()).tag(Optional($0)) }
                }
            }
            if card.isExtra(row) && !row.saved {
                Button("Remove this set", systemImage: "minus.circle", role: .destructive) { remove(row) }
            }
        } label: {
            if stacked {
                Text(stackedTitle(card, row, index: index)).font(.headline).foregroundStyle(Color.primary).numeric()
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            } else {
                SetNumber(text: row.set.kind == .working ? "\(index + 1)" : String(row.set.kind.rawValue.prefix(1)), lit: lit, plain: row.saved)
            }
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(reserve ? "Set \(index + 1), set type and reps in reserve" : "Set \(index + 1), set type")
    }

    /// "Set 3, target 8 reps", the heading of a stacked set.
    private func stackedTitle(_ card: DayCard, _ row: DayRow, index: Int) -> String {
        let last = card.movement.isDeload == true ? nil : sheet.history[card.id]?.last[row.slot]
        guard correction?.row != row.id, let aim = target(card, row, last: last) else { return "Set \(index + 1)" }
        return "Set \(index + 1), \(aim.label.lowercased()) \(aim.value) \(card.movement.mode == .timed ? "seconds" : "reps")"
    }

    private func target(_ card: DayCard, _ row: DayRow, last: LoggedSet?) -> (label: String, value: String)? {
        guard custom.showTarget else { return nil }
        let number = ProgrammeEntry.target(card.movement, slot: row.slot, entry: row.set,
                                           history: sheet.history[card.id] ?? SetHistory())
        switch custom.targetStyle {
        case .number:
            break
        case .range:
            if let low = card.movement.lowerReps, let high = card.movement.upperReps { return ("Range", "\(low)–\(high)") }
        case .beat:
            if let reps = last.flatMap({ Int($0.reps) }) { return ("Beat", "\(reps + 1)") }
        }
        return ("Target", "\(number)")
    }

    /// What was lifted before shows for the lit set only. The rest is about the set itself.
    private func historyLine(_ card: DayCard, _ row: DayRow, lit: Bool) -> String? {
        let unit = card.movement.mode == .timed ? " s" : ""
        var parts: [String] = []
        if row.set.kind != .working { parts.append(row.set.kind.rawValue) }
        if custom.showRIR, let rir = row.set.rir { parts.append("RIR \(rir)") }
        if card.isExtra(row) { parts.append("Extra set, today only") }
        if lit, card.movement.isDeload != true, let past = sheet.history[card.id] {
            if custom.showLast, let last = past.last[row.slot] { parts.append("Last \(last.shortSummary)") }
            if custom.showBest, let best = past.best(for: row.slot, entry: row.set) {
                parts.append(row.set.kilograms.map { "Best at \($0.kilogramText) kg: \(best)\(unit)" } ?? "Best \(best)\(unit)")
            }
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    // MARK: Typing

    // Rows can be removed while a field is still closing, so fields find their set by ID.
    private func weight(_ id: UUID) -> Binding<String> {
        Binding {
            correction.flatMap { $0.row == id ? $0.weight : nil } ?? sheet.row(id)?.set.weight ?? ""
        } set: { value in
            if correction?.row == id { correction?.weight = value } else { typeIn(id) { $0.weight = value } }
        }
    }

    private func reps(_ id: UUID) -> Binding<String> {
        Binding {
            correction.flatMap { $0.row == id ? $0.reps : nil } ?? sheet.row(id)?.set.reps ?? ""
        } set: { value in
            if correction?.row == id { correction?.reps = value } else { typeIn(id) { $0.reps = value } }
        }
    }

    /// A field can write its text back unchanged, which isn't a change. A set that has been saved is
    /// only changed by a correction.
    private func typeIn(_ id: UUID, _ change: (inout LoggedSet) -> Void) {
        guard let row = sheet.row(id), !row.saved else { return }
        var set = row.set
        change(&set)
        guard set != row.set else { return }
        undo = nil
        sheet.edit(id) { $0 = set }
    }

    private func note(_ cardID: UUID) -> Binding<String> {
        Binding {
            sheet.cards.first { $0.id == cardID }?.movement.notes ?? ""
        } set: { value in
            guard let i = sheet.cards.firstIndex(where: { $0.id == cardID }), sheet.cards[i].movement.notes != value else { return }
            undo = nil
            sheet.cards[i].movement.notes = value
        }
    }

    private func needsWeight(_ set: LoggedSet) -> Bool { set.mode.usesLoad && set.kilograms == nil }

    /// The set as it would be saved: with its correction, if it is being corrected.
    private func entered(_ id: UUID) -> LoggedSet? {
        guard var set = sheet.row(id)?.set else { return nil }
        if let correction, correction.row == id {
            set.weight = correction.weight
            set.reps = correction.reps
        }
        return set
    }

    private func canSave(_ id: UUID) -> Bool { entered(id)?.canComplete == true }

    /// The − and + buttons above the keyboard for the weight being typed.
    private func adjust(_ id: UUID, by step: Double) {
        let now = entered(id)?.kilograms ?? 0
        let next = max(0, ((now + step) * 1000).rounded() / 1000)
        weight(id).wrappedValue = next > 0 ? next.kilogramText : ""
        if next != now { Haptic.tick() }
    }

    // MARK: Saving, correcting and deleting

    private func tapTick(_ row: DayRow) {
        if row.saved { return startCorrection(row) }
        // Read again, as the last key pressed may be newer than the row on screen.
        guard let set = entered(row.id) else { return }
        guard set.canComplete else { return pointOut(row.id, load: needsWeight(set)) }
        let card = sheet.card(holding: row.id)?.id
        save([row.id])
        // The next exercise can be below the bottom of the screen.
        if let card, sheet.cards.first(where: { $0.id == card })?.isFinished == true,
           let next = active.flatMap({ sheet.card(holding: $0) }), next.id != card { upcoming = next.id }
    }

    /// Says what is missing from a set that was ticked: the field shakes, and opens for typing.
    private func pointOut(_ id: UUID, load: Bool) {
        let field = FieldID(set: id, load: load)
        Haptic.warning()
        withAnimation(Motion.save(reduceMotion)) {
            hint = id
            active = id
        }
        if !reduceMotion { withAnimation(.linear(duration: 0.35)) { nudges[field, default: 0] += 1 } }
        focused = field
    }

    /// `onward` moves to the next set's reps, for the button above the keyboard.
    private func save(_ ids: [UUID], onward: Bool = false) {
        let entries = sheet.entries(ids)
        guard !entries.isEmpty, entries.allSatisfy({ $0.set.canComplete }) else { return }
        let now = sheet.recordedAt ?? .now
        // Kept until the save succeeds, so nothing is lost if it fails.
        flushDraft()
        do {
            let workout = try repository.saveSets(entries, plan: plan, sessionID: sheet.sessionID,
                                                  startedAt: sheet.startedAt ?? now, now: now)
            sheet.workoutDate = workout.startedAt
        } catch {
            problem = Problem(title: "Set not saved")
            return
        }
        let next = ids.last.flatMap { sheet.next(after: $0) }
        withAnimation(Motion.save(reduceMotion)) {
            sheet.markSaved(ids, at: now)
            active = next?.id
        }
        sheet.startedAt = nil
        finishChange()
        if sheet.isFinished || !raised.isDisjoint(with: ids) { Haptic.finish() } else { Haptic.tap() }
        hint = nil
        focused = onward ? next.map { FieldID(set: $0.id, load: needsWeight($0.set)) } : nil
        dropStaleFocus()
    }

    /// Lets go of a field that has left the screen, so nothing opens it again later.
    private func dropStaleFocus() {
        Task { @MainActor in if openField == nil && focused != nil { focused = nil } }
    }

    private func startCorrection(_ row: DayRow) {
        guard correction?.row != row.id else { return }
        focused = nil
        withAnimation(Motion.save(reduceMotion)) {
            hint = nil
            correction = Correction(row: row.id, weight: row.set.weight, reps: row.set.reps)
        }
    }

    private func endCorrection() {
        focused = nil
        if correction != nil { withAnimation(Motion.save(reduceMotion)) { correction = nil } }
        dropStaleFocus()
    }

    private func applyCorrection() {
        guard let id = correction?.row, let old = sheet.row(id)?.set, let new = entered(id), new.canComplete else { return }
        if new != old {
            guard change("Changed \(old.detail) to \(new.detail)", { try repository.correctSet(new, in: sheet.sessionID) }) else { return }
            sheet.edit(id) { $0 = new }
            finishChange(keepingUndo: true)
            Haptic.tap()
        }
        endCorrection()
    }

    /// Set type and reps in reserve apply straight away, also to a saved set.
    private func alter(_ row: DayRow, _ edit: (inout LoggedSet) -> Void) {
        guard var set = sheet.row(row.id)?.set else { return }
        edit(&set)
        if row.saved {
            guard change("Changed \(row.set.detail)", { try repository.correctSet(set, in: sheet.sessionID) }) else { return }
            sheet.edit(row.id) { $0 = set }
            finishChange(keepingUndo: true)
        } else {
            undo = nil
            sheet.edit(row.id) { $0 = set }
        }
    }

    /// Takes away an extra set that was added for today and never saved.
    private func remove(_ row: DayRow) {
        focused = nil
        undo = nil
        withAnimation(Motion.save(reduceMotion)) { sheet.removeRow(row.id) }
    }

    private func delete(_ row: DayRow) {
        guard change("Deleted \(row.set.detail)", { try repository.deleteSet(row.id, in: sheet.sessionID) }) else { return }
        Haptic.tap()
        endCorrection()
        withAnimation(Motion.save(reduceMotion)) { sheet.removeRow(row.id) }
        // Deleting the only set removes the workout as well.
        if (try? SessionEntry.find(sheet.sessionID, in: context)) == nil { sheet.workoutDate = nil }
        finishChange(keepingUndo: true)
    }

    /// Makes a change to the saved workout that can be undone.
    private func change(_ text: String, _ work: () throws -> Void) -> Bool {
        flushDraft()
        do {
            let copy = try SessionEntry.find(sheet.sessionID, in: context).map { WorkoutCopy($0) }
            let before = sheet
            try work()
            undo = Undo(text: text, sheet: before, workout: copy)
            return true
        } catch {
            problem = Problem(title: "Change not saved")
            return false
        }
    }

    private func finishChange(keepingUndo: Bool = false) {
        if !keepingUndo { undo = nil }
        withAnimation(Motion.save(reduceMotion)) { findRaised() }
        revision = DataRevision.shared.value
        flushDraft()
    }

    private func findRaised() {
        raised = RaisedMax.sets(among: sheet.rows.filter(\.saved).map(\.id), in: context)
    }

    private func performUndo(_ last: Undo) {
        do {
            try repository.undo(workout: last.workout, plan: plan, movements: last.movements)
        } catch {
            problem = Problem(title: "Couldn’t undo that", detail: "Try again.")
            return
        }
        endCorrection()
        withAnimation(Motion.save(reduceMotion)) {
            sheet = last.sheet
            finishChange()
            load()
        }
    }

    private func leave() {
        saveNotes()
        flushDraft()
    }

    /// Notes on exercises that already have saved sets are saved when typing ends.
    private func saveNotes() {
        guard loaded else { return }
        for i in sheet.cards.indices {
            let card = sheet.cards[i]
            guard !card.savedRows.isEmpty, card.movement.notes != card.openedNotes else { continue }
            do {
                try repository.changeNote(card.movement.notes, movementID: card.id, in: sheet.sessionID)
                sheet.cards[i].openedNotes = card.movement.notes
                revision = DataRevision.shared.value
            } catch { problem = Problem(title: "Note not saved") }
        }
    }

    // MARK: Changing the day's exercises

    private var choiceTitle: String {
        guard let chosen else { return "" }
        if let card = chosen.card { return "Swap \(card.movement.name) for \(chosen.name)?" }
        return "Add \(chosen.name)?"
    }

    private func choiceMessage(_ choice: Chosen) -> String {
        guard let card = choice.card else { return "It goes at the end of today’s exercises." }
        return card.savedRows.isEmpty ? "The program only changes if you choose it."
            : "Sets you’ve already saved stay under \(card.movement.name)."
    }

    private func place(_ choice: Chosen, inProgram: Bool) {
        let name = choice.name
        rearrange((choice.card == nil ? "Added \(name)" : "Swapped in \(name)") + (inProgram ? ", program changed too" : " for today")) { sheet in
            let new: WorkoutExercise?
            if let card = choice.card {
                new = sheet.swap(card.id, for: name, entry: choice.entry)
            } else {
                new = sheet.add(name, entry: choice.entry, planID: plan.id)
            }
            guard inProgram, let new else { return nil }
            return sheet.programDay(including: new)
        }
    }

    private func addToProgram(_ card: DayCard) {
        rearrange("Program changed") { $0.programDay(including: card.movement) }
    }

    private func remove(_ card: DayCard) {
        rearrange("Removed \(card.movement.name)") { sheet in
            sheet.removeExercise(card.id)
            return nil
        }
    }

    private func setPlannedWeight(_ kg: Double, for card: DayCard) {
        // Dated to the sets it came from, so next time each set still opens at its own weight.
        let date = card.savedRows.compactMap(\.set.completedAt).max() ?? .now
        rearrange("Planned weight is now \(kg.kilogramText) kg", at: date) { sheet in
            var items = sheet.program
            if let i = items.firstIndex(where: { $0.id == card.id }) { items[i].weight = kg.kilogramText }
            return items
        }
    }

    /// Changes which exercises are on the day, and the program if `edit` returns new items. The day is
    /// then loaded again, so it looks the way it will when it is reopened.
    private func rearrange(_ text: String, at date: Date = .now, _ edit: (inout DaySheet) -> [PlanMovement]?) {
        endCorrection()
        flushDraft()
        let before = sheet
        let movements = plan.movements
        var changed = sheet
        let items = edit(&changed)
        do {
            if let items { try repository.changeProgram(plan, to: items, at: date) }
        } catch {
            problem = Problem(title: "Program not changed", detail: "Try again.")
            return
        }
        sheet = changed
        finishChange()
        load()
        undo = Undo(text: text, sheet: before, movements: items == nil ? nil : movements)
    }

    private func startSeparately() {
        pendingDraft?.cancel()
        DayEntryDraft.clear(plan.id)
        undo = nil
        endCorrection()
        load(separately: true)
    }

    // MARK: Loading and drafts

    private func load(separately: Bool = false) {
        do {
            sheet = try DaySheet.load(plan, separately: separately, in: context)
            revision = DataRevision.shared.value
            loadedAt = .now
            loaded = true
            unreadable = false
            findRaised()
            loadFullHistory()
        } catch {
            unreadable = true
        }
    }

    /// Back in the app with no reps typed: on a new day the rows start again.
    private func resume() {
        guard loaded, !sheet.hasTypedReps, !Calendar.current.isDateInToday(loadedAt) else { return }
        undo = nil
        endCorrection()
        load()
    }

    /// Workouts changed on another screen, such as an edit in the calendar. Typed sets are kept.
    private func takeIn(_ value: Int) {
        guard loaded, value != revision else { return }
        undo = nil
        endCorrection()
        flushDraft()
        load()
    }

    /// Reads every past set for the day's exercises on a background context, then updates targets and
    /// best at a load. A newer load makes an older result stale.
    private func loadFullHistory() {
        let token = UUID()
        historyToken = token
        let container = context.container
        let movements = sheet.cards.map(\.movement)
        let wanted = sheet.cards.map { (id: $0.id, key: $0.movement.key, mode: $0.movement.mode) }
        let current = sheet.sessionID
        let day = plan.id
        Task {
            let full = try? await Task.detached(priority: .userInitiated) {
                try DayHistory.load(for: movements, in: ModelContext(container), excluding: current, on: day)
            }.value
            guard let full, historyToken == token else { return }
            for item in wanted {
                let past = full[item.key]?[item.mode]
                sheet.history[item.id] = past?.comparisons ?? SetHistory()
                sheet.previous[item.id] = past?.previous ?? []
            }
        }
    }

    private func scheduleDraft() {
        guard loaded else { return }
        pendingDraft?.cancel()
        pendingDraft = Task { @MainActor in
            do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
            storeDraft()
        }
    }

    private func flushDraft() {
        pendingDraft?.cancel()
        storeDraft()
    }

    private func storeDraft() {
        guard loaded else { return }
        // Typing reps starts a workout; changing a weight or a note doesn't.
        if sheet.workoutDate == nil {
            if !sheet.hasTypedReps {
                sheet.startedAt = nil
                sheet.recordedAt = nil
            } else if sheet.startedAt == nil {
                sheet.startedAt = .now
            }
        }
        do { try sheet.store(for: plan.id) } catch { problem = Problem(title: "Couldn’t keep what you typed", detail: "Your iPhone may be out of space. Save your sets before you leave this screen.") }
    }
}
