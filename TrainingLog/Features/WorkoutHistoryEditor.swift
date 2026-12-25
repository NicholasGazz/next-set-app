import SwiftUI

struct WorkoutHistoryEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var start: Date
    @State private var end: Date
    @State private var notes: String
    @State private var failed = false
    @State private var entries: [WorkoutExercise]
    @State private var confirmingDelete = false
    @Environment(\.appAccent) private var accent
    @Environment(\.dynamicTypeSize) private var textSize
    @FocusState private var focus: Field?
    private let originalStart: Date
    private let title: String

    private enum Field: Hashable { case weight(UUID), reps(UUID) }

    private let delete: () -> Bool
    private let commit: (Date, Date, String, [WorkoutExercise]) -> Bool

    init(session: WorkoutSession, entries: [WorkoutExercise], days: [UUID: String] = [:], delete: @escaping () -> Bool,
         commit: @escaping (Date, Date, String, [WorkoutExercise]) -> Bool) {
        originalStart = session.startedAt
        self.commit = commit
        let date = session.startedAt.formatted(.australian.day().month(.abbreviated))
        let names = Set(entries.compactMap(\.sourcePlanID)).compactMap { days[$0] }
        title = names.count == 1 ? "\(names[0]), \(date)" : "Workout, \(date)"
        self.delete = delete
        _start = State(initialValue: session.startedAt)
        _end = State(initialValue: session.finishedAt ?? session.startedAt)
        _notes = State(initialValue: session.notes)
        _entries = State(initialValue: entries)
    }

    var body: some View {
        NavigationStack {
            ThemedForm {
                Section {
                    DatePicker("Started", selection: $start, in: ...Date.now)
                    DatePicker("Finished", selection: $end, in: ...Date.now)
                    TextField("Name or notes", text: $notes, axis: .vertical)
                } footer: {
                    if end < start { Text("The workout has to finish after it starts.").foregroundStyle(DashboardStyle.destructive) }
                }
                ForEach($entries) { $entry in
                    Section {
                        ForEach($entry.sets) { $set in
                            setRow($set, number: (entry.sets.firstIndex { $0.id == set.id } ?? 0) + 1)
                                .listRowSeparator(.hidden)
                        }
                        .onDelete { entry.sets.remove(atOffsets: $0) }
                        Button { addSet(to: $entry) } label: {
                            Label("Add set", systemImage: "plus").fontWeight(.semibold).foregroundStyle(accent.accent)
                        }
                        TextField("Note", text: $entry.notes, axis: .vertical).font(.subheadline)
                    } header: {
                        ListHeading(entry.name)
                    } footer: {
                        if entry.sets.isEmpty { Note("With no sets, this exercise is taken out when you save.") }
                    }
                }
                Section {
                    Button("Delete workout", role: .destructive) { confirmingDelete = true }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .confirmationDialog("Delete this workout?", isPresented: $confirmingDelete, titleVisibility: .visible) {
                Button("Delete workout", role: .destructive) { if delete() { dismiss() } else { failed = true } }
            } message: {
                Text("Its sets are removed from Stats and records. You can only get it back by restoring a backup.")
            }
            .alert("Workout not changed", isPresented: $failed) { Button("OK") {} } message: { Text("Try again. What you typed is still here.") }
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { focus = nil }.fontWeight(.semibold)
                }
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        var updated = entries.filter { !$0.sets.isEmpty }
                        let shift = start.timeIntervalSince(originalStart)
                        for i in updated.indices {
                            for j in updated[i].sets.indices {
                                if let time = updated[i].sets[j].completedAt {
                                    updated[i].sets[j].completedAt = min(end, max(start, time.addingTimeInterval(shift)))
                                }
                            }
                        }
                        if commit(start, end, notes, updated) { dismiss() }
                        else { failed = true }
                    }.disabled(end < start || sets.isEmpty || sets.contains { !$0.canComplete })
                }
            }
        }
    }

    private var sets: [LoggedSet] { entries.flatMap(\.sets) }

    /// One line a set: its number and type, the weight and the reps.
    private func setRow(_ set: Binding<LoggedSet>, number: Int) -> some View {
        let value = set.wrappedValue
        return AdaptiveRow(spacing: 8, alignment: .center) {
            Menu {
                Picker("Set type", selection: set.kind) {
                    ForEach(SetKind.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
            } label: {
                Text(value.kind == .working ? "\(number)" : String(value.kind.rawValue.prefix(1)))
                    .font(.footnote.weight(.semibold)).foregroundStyle(accent.accent)
                    .frame(width: 28, height: 28)
                    .background(DashboardStyle.field, in: RoundedRectangle(cornerRadius: DashboardStyle.radius(9)))
                    .frame(width: 44, height: 44, alignment: .leading).contentShape(Rectangle())
            }
            .accessibilityLabel("Set \(number), \(value.kind.rawValue)")
            if value.mode.usesLoad {
                field(set.weight, unit: "kg", label: "Set \(number) \(value.mode.loadLabel)", keyboard: .decimalPad,
                      id: .weight(value.id), identifier: "workout.weight")
                if !textSize.isAccessibilitySize {
                    Text("×").foregroundStyle(DashboardStyle.secondary).accessibilityHidden(true)
                }
            }
            field(set.reps, unit: value.mode == .timed ? "s" : "reps",
                  label: "Set \(number) \(value.mode == .timed ? "seconds" : "reps")", keyboard: .numberPad,
                  id: .reps(value.id), identifier: "workout.reps")
        }
    }

    private func field(_ text: Binding<String>, unit: String, label: String, keyboard: UIKeyboardType, id: Field,
                       identifier: String) -> some View {
        SetField(text: text, unit: unit, label: label, identifier: identifier, keyboard: keyboard, id: id, focus: $focus,
                 look: .boxed, stacked: textSize.isAccessibilitySize) { EmptyView() }
    }

    /// Starts from the set before it, so usually nothing needs typing.
    private func addSet(to entry: Binding<WorkoutExercise>) {
        let last = entry.wrappedValue.sets.last
        var set = LoggedSet(weight: last?.weight ?? "", reps: last?.reps ?? "", metric: last?.metric ?? entry.wrappedValue.metric)
        set.completedAt = last?.completedAt ?? end
        set.programmeSetIndex = entry.wrappedValue.sets.compactMap(\.programmeSetIndex).max().map { $0 + 1 }
        entry.wrappedValue.sets.append(set)
    }
}
