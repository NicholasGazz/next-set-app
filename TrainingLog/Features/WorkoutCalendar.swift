import SwiftUI
import SwiftData

/// A month grid with each day you trained filled in. Tapping a day lists its workouts, which
/// can be edited or deleted. Only the visible month and day are fetched.
struct WorkoutCalendar: View {
    @Environment(\.modelContext) private var context
    @Environment(\.appAccent) private var accent
    @State private var month: Date = Calendar.current.dateInterval(of: .month, for: .now)?.start ?? .now
    @State private var day: Date = Calendar.current.startOfDay(for: .now)
    @State private var trained: Set<Date> = []
    @State private var sessions: [WorkoutSession] = []
    @State private var editing: WorkoutSession?
    @State private var deleting: WorkoutSession?
    @State private var failure: String?
    /// Program day names, to title each workout.
    @State private var dayNames: [UUID: String] = [:]
    @State private var unreadable = false
    /// Which way the month and the day last moved, so the new one comes in from that side.
    @State private var monthForward = true
    @State private var dayForward = true
    @Namespace private var ring
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var calendar: Calendar {
        var calendar = Calendar.current
        calendar.firstWeekday = TrainingWeek.calendar.firstWeekday
        return calendar
    }

    var body: some View {
        let revision = DataRevision.shared.value
        ScrollView {
            VStack(alignment: .leading, spacing: DashboardStyle.space(14)) {
                Panel(inset: 10) {
                    ZStack(alignment: .top) {
                        monthGrid.id(month).transition(.arriving(forward: monthForward, reduce: reduceMotion))
                    }
                }
                ZStack(alignment: .topLeading) {
                    workouts.id(day).transition(.arriving(forward: dayForward, reduce: reduceMotion))
                }
            }
            .padding(16)
        }
        .background(DashboardStyle.canvas)
        .navigationTitle(month.formatted(.australian.month(.wide).year()))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button("Previous month", systemImage: "chevron.left") { shift(-1) }
                Button("Next month", systemImage: "chevron.right") { shift(1) }.disabled(isCurrentMonth)
            }
        }
        .task(id: [month.timeIntervalSince1970, Double(revision)]) { loadMonth() }
        .task(id: [day.timeIntervalSince1970, Double(revision)]) { loadDay() }
        .sheet(item: $editing) { session in
            if let entries = try? session.exercises() {
                WorkoutHistoryEditor(session: session, entries: entries, days: dayNames, delete: { delete(session) }) { start, end, notes, exercises in
                    do {
                        try TrainingRepository(context: context)
                            .updateWorkout(session, start: start, end: end, notes: notes, exercises: exercises)
                        day = calendar.startOfDay(for: start)
                        month = calendar.dateInterval(of: .month, for: start)?.start ?? month
                        return true
                    } catch {
                        return false
                    }
                }
            } else {
                ContentUnavailableView("Couldn’t read this workout", systemImage: "exclamationmark.triangle",
                                       description: Text("Nothing was changed or deleted. Close this and try again."))
            }
        }
        .confirmationDialog("Delete this workout?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible, presenting: deleting) { session in
            Button("Delete workout", role: .destructive) { delete(session) }
        } message: { _ in
            Text("Its sets are removed from Stats and records. You can only get it back by restoring a backup.")
        }
        .alert("Workout not deleted", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK") {}
        } message: { Text(failure ?? "") }
    }

    /// The chosen day's name and what was done on it.
    private var workouts: some View {
        VStack(alignment: .leading, spacing: DashboardStyle.space(14)) {
            DashboardHeading(title: day.formatted(.australian.weekday(.wide).day().month(.wide))).padding(.horizontal, 4)
            if unreadable {
                ReadFailure(what: "this day", retry: { loadMonth(); loadDay() })
            } else if sessions.isEmpty {
                Text("No workout on this day.").font(.subheadline).foregroundStyle(DashboardStyle.secondary).padding(.horizontal, 4)
            }
            ForEach(sessions) { session in workoutCard(session) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func workoutCard(_ session: WorkoutSession) -> some View {
        let exercises = try? session.exercises()
        return Button {
            editing = session
        } label: {
            Panel {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(WorkoutTitle.text(notes: session.notes, exercises: exercises ?? [], days: dayNames)).font(.headline)
                        Text(facts(session, exercises ?? [])).font(.footnote).foregroundStyle(DashboardStyle.secondary).numeric()
                    }
                    Spacer(minLength: 0)
                    Chevron()
                }
                Divider()
                if let exercises {
                    ForEach(exercises) { exercise in
                        AdaptiveRow(spacing: 2, alignment: .firstTextBaseline) {
                            Text(exercise.name)
                            FillingSpace()
                            Text(exercise.setsLine).foregroundStyle(DashboardStyle.secondary).numeric()
                        }
                        .font(.subheadline)
                    }
                } else {
                    Text("Couldn’t read this workout’s sets. Nothing was deleted.").font(.subheadline).foregroundStyle(DashboardStyle.caution)
                }
            }
            .multilineTextAlignment(.leading)
        }
        .buttonStyle(PressStyle())
        .contextMenu {
            Button("Edit workout", systemImage: "pencil") { editing = session }
            Button("Delete workout", systemImage: "trash", role: .destructive) { deleting = session }
        }
        .accessibilityHint("Edits this workout")
        .accessibilityIdentifier("calendar.workout")
    }

    private func facts(_ session: WorkoutSession, _ exercises: [WorkoutExercise]) -> String {
        let sets = exercises.reduce(0) { $0 + $1.sets.count }
        // Assistance isn't weight lifted.
        let volume: Double = exercises.filter { $0.mode != .assisted }.flatMap(\.sets)
            .map { ($0.kilograms ?? 0) * (Double($0.reps) ?? 0) }.reduce(0, +)
        return [WorkoutTitle.times(session.startedAt, session.finishedAt), "\(sets) \(sets == 1 ? "set" : "sets")",
                volume > 0 ? ProgressReview.mass(volume) : nil].compactMap { $0 }.joined(separator: ", ")
    }

    private var isCurrentMonth: Bool {
        calendar.isDate(month, equalTo: .now, toGranularity: .month)
    }

    private var cells: [Date?] {
        guard let interval = calendar.dateInterval(of: .month, for: month),
              let count = calendar.range(of: .day, in: .month, for: month)?.count else { return [] }
        let weekday = calendar.component(.weekday, from: interval.start)
        let leading = (weekday - calendar.firstWeekday + 7) % 7
        let days: [Date?] = (0..<count).map { calendar.date(byAdding: .day, value: $0, to: interval.start) }
        return Array(repeating: nil, count: leading) + days
    }

    private var weekdayLetters: [String] {
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        return (0..<7).map { symbols[(calendar.firstWeekday - 1 + $0) % 7] }
    }

    private var monthGrid: some View {
        Group {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 2) {
                ForEach(Array(weekdayLetters.enumerated()), id: \.offset) { _, letter in
                    Text(letter).font(.footnote.weight(.semibold)).foregroundStyle(DashboardStyle.secondary).padding(.bottom, 4)
                }
                ForEach(Array(cells.enumerated()), id: \.offset) { _, cell in
                    if let date = cell { dayButton(date) } else { Color.clear.frame(height: 44) }
                }
            }
        }
    }

    private func dayButton(_ date: Date) -> some View {
        let selected = calendar.isDate(date, inSameDayAs: day)
        let didTrain = trained.contains(calendar.startOfDay(for: date))
        let future = date > .now
        return Button {
            choose(calendar.startOfDay(for: date))
        } label: {
            Text(calendar.component(.day, from: date).formatted())
                .font(.body.weight(didTrain ? .semibold : .regular)).numeric()
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .foregroundStyle(didTrain ? DashboardStyle.highlightInk : future ? DashboardStyle.secondary : Color.primary)
                .frame(width: 36, height: 36)
                .background(didTrain ? DashboardStyle.highlightColour : Color.clear, in: Circle())
                .overlay { if calendar.isDateInToday(date) && !didTrain { Circle().strokeBorder(accent.accent.opacity(0.6), lineWidth: 1.5) } }
                .padding(4)
                .overlay {
                    if selected {
                        Circle().strokeBorder(accent.accent, lineWidth: 2.5)
                            .matchedGeometryEffect(id: reduceMotion ? "\(date)" : "ring", in: ring)
                            .allowsHitTesting(false)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .disabled(future)
        .accessibilityLabel("\(date.formatted(.australian(.long, .omitted)))\(didTrain ? ", trained" : "")")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func shift(_ months: Int) {
        guard let next = calendar.date(byAdding: .month, value: months, to: month), next <= .now else { return }
        Haptic.tick()
        monthForward = months > 0
        withAnimation(Motion.period(reduceMotion)) {
            month = next
            loadMonth()
        }
    }

    private func choose(_ date: Date) {
        guard date != day else { return }
        Haptic.tick()
        dayForward = date > day
        withAnimation(Motion.period(reduceMotion)) {
            day = date
            loadDay()
        }
    }

    private func loadMonth() {
        guard let interval = calendar.dateInterval(of: .month, for: month) else { return }
        let start = interval.start, end = interval.end
        do {
            let rows = try context.fetch(FetchDescriptor<IndexedSession>(
                predicate: #Predicate { $0.startedAt >= start && $0.startedAt < end }))
            trained = Set(rows.map { calendar.startOfDay(for: $0.startedAt) })
        } catch { unreadable = true }
    }

    private func loadDay() {
        let start = calendar.startOfDay(for: day)
        guard let end = calendar.date(byAdding: .day, value: 1, to: start) else { return }
        do {
            let plans = try context.fetch(FetchDescriptor<TrainingPlan>())
            dayNames = Dictionary(plans.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
            sessions = try context.fetch(FetchDescriptor<WorkoutSession>(
                predicate: #Predicate { $0.startedAt >= start && $0.startedAt < end && $0.finishedAt != nil },
                sortBy: [SortDescriptor(\WorkoutSession.startedAt)]))
            unreadable = false
        } catch {
            sessions = []
            unreadable = true
        }
    }

    @discardableResult
    private func delete(_ session: WorkoutSession) -> Bool {
        do {
            try TrainingRepository(context: context).deleteWorkout(session)
            deleting = nil
            return true
        } catch {
            failure = "Nothing was changed. Try again."
            return false
        }
    }
}

/// What a workout is called: the program day it came from, then your own name for it, then its exercises.
enum WorkoutTitle {
    static func text(notes: String, exercises: [WorkoutExercise], days: [UUID: String]) -> String {
        var names: [String] = []
        for id in exercises.compactMap(\.sourcePlanID) {
            if let name = days[id], !names.contains(name) { names.append(name) }
        }
        if !names.isEmpty { return names.joined(separator: " and ") }
        if !notes.isEmpty { return notes }
        return exercises.isEmpty ? "Workout" : exercises.map(\.name).joined(separator: ", ")
    }

    /// "9:12 to 10:21 am", without saying am or pm twice.
    static func times(_ start: Date, _ end: Date?) -> String {
        span(start.formatted(.australian(.omitted, .shortened)), end?.formatted(.australian(.omitted, .shortened)))
    }

    /// Two written times as one. A phone on 24-hour time has no am or pm to drop.
    static func span(_ from: String, _ to: String?) -> String {
        guard let to else { return from }
        if from == to { return from }
        let marker = to.suffix(3)
        let same = marker.last?.isLetter == true && from.hasSuffix(marker)
        return "\(same ? String(from.dropLast(3)) : from) to \(to)"
    }
}
