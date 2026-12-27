import SwiftUI
import Charts
import SwiftData

struct AnalyticsView: View {
    var body: some View { Rereadable { StatsTab() } }
}

/// The set a session's number came from, so Stats can say "90 kg × 8 on 21 Dec".
enum LeadingSet {
    static func of(_ sets: [LoggedSet], metric: String, formula: OneRMFormula) -> LoggedSet? {
        func reps(_ set: LoggedSet) -> Double { Double(Int(set.reps) ?? 0) }
        func estimate(_ set: LoggedSet) -> Double {
            let point = StrengthPoint(id: set.id, date: .distantPast, sets: [set])
            return formula.value(epley: point.estimatedMax, brzycki: point.brzyckiMax) ?? 0
        }
        func best(_ score: (LoggedSet) -> Double) -> LoggedSet? {
            sets.max { score($0) == score($1) ? reps($0) < reps($1) : score($0) < score($1) }
        }
        switch metric {
        case "Estimated 1RM": return best(estimate).flatMap { estimate($0) > 0 ? $0 : nil }
        case "Weight", "Maximum added load", "Relative strength": return best { $0.kilograms ?? 0 }
        case "Heaviest single": return sets.filter { Int($0.reps) == 1 }.max { ($0.kilograms ?? 0) < ($1.kilograms ?? 0) }
        case "Least assistance": return best { -($0.kilograms ?? 0) }
        case "Reps": return best(reps)
        default: return nil
        }
    }
}

private struct StatsTab: View {
    @Environment(\.modelContext) private var context
    @Environment(\.appAccent) private var accent
    @Environment(\.openTab) private var openTab
    @Environment(\.readAgain) private var readAgain
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Query(sort: \IndexedExercise.name) private var logged: [IndexedExercise]
    @Query private var plans: [TrainingPlan]
    @Query private var customExercises: [CustomExercise]
    @Query(sort: \WeighIn.recordedAt, order: .reverse) private var weights: [WeighIn]
    @AppStorage(SettingKey.selectedExercise) private var selected = ""
    @State private var tracking = ExerciseMetric.load
    @State private var metric = "Estimated 1RM"
    @State private var months = Appearance.shared.custom.defaultMonths
    @State private var chosenLoad: Double?
    @State private var choosingExercise = false
    @State private var summaries: [ExerciseSummary] = []
    @State private var loadHistory: [StrengthPoint] = []
    /// The sets of the last session on the chart.
    @State private var lastSets: [LoggedSet] = []
    /// The exercise whose summaries have been read, so a new one never flashes up as empty.
    @State private var readKey: String?
    @State private var unreadable = false

    private struct Choices {
        var keys: [String] = []
        var names: [String: String] = [:]
        var plannedModes: [String: Set<ExerciseMetric>] = [:]
    }

    private var choices: Choices {
        var result = Choices()
        for row in logged where result.names[row.key] == nil { result.names[row.key] = row.name }
        for plan in plans {
            for item in (try? plan.items()) ?? [] {
                let key = ExerciseCatalogue.key(item.name, id: item.catalogueID)
                if result.names[key] == nil { result.names[key] = item.name }
                result.plannedModes[key, default: []].insert(item.metric ?? .load)
            }
        }
        for custom in customExercises where result.names[custom.key] == nil { result.names[custom.key] = custom.name }
        let names = result.names
        result.keys = names.keys.sorted {
            let left = names[$0] ?? $0, right = names[$1] ?? $1
            return left == right ? $0 < $1 : left.localizedStandardCompare(right) == .orderedAscending
        }
        return result
    }

    var body: some View {
        let choices = self.choices
        let key = choices.names[selected] != nil ? selected : (choices.keys.first ?? "")
        let revision = DataRevision.shared.value
        let modes = self.modes(for: key, choices: choices)
        let mode = modes.contains(tracking) ? tracking : (modes.first ?? .load)
        let pinned = Appearance.shared.custom.pinned.filter { choices.names[$0] != nil }
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: DashboardStyle.space(12)) {
                    if unreadable || _logged.fetchError != nil || _plans.fetchError != nil {
                        ReadFailure(what: "your workouts", retry: readAgain)
                    } else if let name = choices.names[key] {
                        exerciseButton(name: name)
                        if !pinned.isEmpty { pinnedRow(pinned, names: choices.names, current: key) }
                        if modes.count > 1 {
                            Picker("Tracking", selection: Binding(get: { mode }, set: { tracking = $0; chosenLoad = nil })) {
                                ForEach(modes) { Text($0.rawValue).tag($0) }
                            }
                            .pickerStyle(.segmented)
                        }
                        chart(key: key, name: name, mode: mode)
                        links(name: name, key: key)
                        formula(for: shownMetric(mode)).font(.footnote).foregroundStyle(DashboardStyle.secondary).padding(.horizontal, 4)
                    } else {
                        EmptyScreen(icon: "chart.bar", title: "No sets yet",
                                    detail: "Save a set on any training day and its progress shows here.") {
                            Button("Go to Home") { openTab(.home) }.buttonStyle(DashboardAction())
                        }
                    }
                }
                .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 16)
            }
            .background(DashboardStyle.canvas)
            .navigationTitle("Stats")
            .sheet(isPresented: $choosingExercise) {
                StatsExercisePicker(choices: choices.keys, names: choices.names, selected: key) { picked in
                    selected = picked
                    chosenLoad = nil
                    choosingExercise = false
                }
            }
            .task(id: "\(key)|\(revision)") {
                do {
                    summaries = try SummaryTable.rows(key, in: context)
                    readKey = key
                } catch { unreadable = true }
            }
            .task(id: "\(key)|\(mode.rawValue)|\(metric)|\(revision)") {
                do {
                    loadHistory = metric == "Reps at load" ? try SetTable.strengthHistory(key, mode: mode, in: context) : []
                    let last = try SummaryTable.latest(key, mode: mode, in: context)
                    lastSets = try last.flatMap { try SetTable.strengthHistory(key, mode: mode, since: $0, in: context).last?.sets } ?? []
                } catch { unreadable = true }
            }
        }
        // A new default in Settings applies straight away, not at the next launch.
        .onChange(of: Appearance.shared.custom.defaultMonths) { _, value in months = value }
        .sensoryFeedback(trigger: "\(selected)|\(metric)|\(months)|\(tracking.rawValue)") { _, _ in
            Appearance.shared.custom.haptics ? .selection : nil
        }
    }

    private func pinnedRow(_ pinned: [String], names: [String: String], current: String) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(pinned, id: \.self) { key in
                    Button {
                        selected = key
                        chosenLoad = nil
                    } label: {
                        Label(names[key] ?? key, systemImage: "pin.fill")
                            .labelStyle(.titleOnly)
                            .font(.subheadline.weight(.medium))
                            .padding(.horizontal, 14).frame(minHeight: 36)
                            .foregroundStyle(Color.primary)
                            .background(key == current ? DashboardStyle.lit(accent) : Color.clear, in: Capsule())
                            .background(DashboardStyle.surface, in: Capsule())
                            .overlay { if key == current { Capsule().strokeBorder(accent.accent, lineWidth: 1.5) } }
                            .frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityAddTraits(key == current ? .isSelected : [])
                }
            }
        }
        .scrollIndicators(.hidden)
    }

    private func modes(for key: String, choices: Choices) -> [ExerciseMetric] {
        var found = Set(summaries.filter { $0.exerciseKey == key }.map(\.metric))
        found.formUnion(choices.plannedModes[key] ?? [])
        let ordered = ExerciseMetric.allCases.filter { found.contains($0) }
        return ordered.isEmpty ? [.load] : ordered
    }

    private func periodLabel(_ months: Int) -> String {
        switch months {
        case 0: "All"
        case 12: "1Y"
        default: "\(months)M"
        }
    }

    private func exerciseButton(name: String) -> some View {
        Button {
            choosingExercise = true
        } label: {
            HStack(spacing: 6) {
                Text(name).font(.title2.weight(.bold)).multilineTextAlignment(.leading)
                Image(systemName: "chevron.up.chevron.down").font(.subheadline.weight(.semibold)).accessibilityHidden(true)
                Spacer(minLength: 0)
            }
            .foregroundStyle(accent.accent)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .padding(.horizontal, 4)
        .accessibilityHint("Chooses another exercise")
        .accessibilityIdentifier("stats.chooseExercise")
    }

    private func links(name: String, key: String) -> some View {
        Panel(inset: 10) {
            NavigationLink {
                LiftHistory(name: name, exerciseKey: key)
            } label: {
                DashboardRow(title: "All sets and notes", icon: "list.bullet")
            }
            Divider()
            NavigationLink {
                MuscleSummary()
            } label: {
                DashboardRow(title: "Sets per muscle group", icon: "chart.bar")
            }
            Divider()
            NavigationLink {
                WorkoutCalendar()
            } label: {
                DashboardRow(title: "Workout calendar", icon: "calendar")
            }
        }
        .buttonStyle(PressStyle())
    }

    private func options(_ mode: ExerciseMetric) -> [String] {
        switch mode {
        case .load: return ["Estimated 1RM", "Weight", "Reps", "Volume", "Reps at load", "Heaviest single", "Relative strength"]
        case .added: return ["Maximum added load", "Reps at load", "Added-load volume"]
        case .assisted: return ["Least assistance", "Reps at load"]
        case .bodyweight: return ["Reps"]
        case .timed: return ["Longest hold"]
        }
    }

    private func choicesOfMetric(_ mode: ExerciseMetric) -> [String] { options(mode) + ["Weekly frequency"] }

    /// The metric on the chart: the one chosen, if this kind of exercise has it.
    private func shownMetric(_ mode: ExerciseMetric) -> String {
        let options = choicesOfMetric(mode)
        return options.contains(metric) ? metric : options[0]
    }

    private func cutoff() -> Date {
        months == 0 ? .distantPast : (Calendar.current.date(byAdding: .month, value: -months, to: .now) ?? .distantPast)
    }

    private func points(_ rows: [ExerciseSummary], loads: [StrengthPoint], metric: String, load: Double?) -> [TrendPoint] {
        switch metric {
        case "Weekly frequency":
            return TrainingWeek.frequency(rows.map { StrengthPoint(id: $0.sessionID, date: $0.startedAt, sets: []) })
        case "Reps at load":
            return loads.compactMap { row in
                row.sets.filter { $0.kilograms == load }.compactMap { Double($0.reps) }.max()
                    .map { TrendPoint(date: row.date, value: $0) }
            }
        default:
            return rows.compactMap { row in value(row, metric: metric).map { TrendPoint(date: row.startedAt, value: $0) } }
        }
    }

    @ViewBuilder
    private func chart(key: String, name: String, mode: ExerciseMetric) -> some View {
        let selection = shownMetric(mode)
        let since = cutoff()
        // The exercise just left stays up for the moment it takes to read the new one, so the line can move to it.
        // If the new one can't be read, the old one's numbers mustn't stay under its name.
        let shownKey = unreadable ? key : readKey ?? key
        let rows = summaries.filter { $0.exerciseKey == shownKey && $0.metric == mode && $0.startedAt >= since }
        let loadRows = loadHistory.filter { $0.date >= since }
        let loads = selection == "Reps at load" ? Set(loadRows.flatMap(\.sets).compactMap(\.kilograms)).sorted() : []
        let load = chosenLoad.flatMap { loads.contains($0) ? $0 : nil } ?? loads.last
        let unit = unit(for: selection)
        let plotted = points(rows, loads: loadRows, metric: selection, load: load)
        let sessions = selection == "Reps at load" ? loadRows.count : rows.count
        let best = selection == "Least assistance" ? plotted.map(\.value).min() : plotted.map(\.value).max()
        Panel {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    metricMenu(mode, selection: selection)
                    Spacer(minLength: 0)
                    if !textSize.isAccessibilitySize, let first = plotted.first, let last = plotted.last, plotted.count > 1, first.value > 0 {
                        let fraction = (last.value - first.value) / first.value
                        Text(fraction.formatted(.percent.precision(.fractionLength(1)).sign(strategy: .always())).withMinusSigns)
                            .font(.subheadline.weight(.semibold)).numeric().rolls(fraction)
                            .foregroundStyle(improved(fraction, metric: selection) ? DashboardStyle.highlightColour : DashboardStyle.secondary)
                            .accessibilityLabel(changeInWords(fraction))
                    }
                }
                if let last = plotted.last {
                    Text("\(format(last.value)) \(unit)").font(.largeTitle.weight(.bold)).numeric().rolls(last.value)
                        .accessibilityLabel("Latest \(selection): \(format(last.value)) \(unit)")
                    if textSize.isAccessibilitySize, let first = plotted.first, plotted.count > 1, first.value > 0 {
                        let fraction = (last.value - first.value) / first.value
                        Text(changeInWords(fraction)).font(.headline).numeric()
                            .foregroundStyle(improved(fraction, metric: selection) ? DashboardStyle.highlightColour : DashboardStyle.secondary)
                    }
                    Text(source(selection, last: last, load: load))
                        .font(.subheadline).foregroundStyle(DashboardStyle.secondary)
                }
            }
            if selection == "Reps at load", let load {
                MenuRow(title: mode.loadLabel.capitalizedFirst, selection: Binding(get: { load }, set: { chosenLoad = $0 })) {
                    ForEach(loads, id: \.self) { Text("\($0.kilogramText) kg").tag($0) }
                }
            }
            if plotted.isEmpty && readKey != key {
                Color.clear.frame(height: 200)
            } else if plotted.isEmpty {
                Text(summaries.isEmpty ? "No sets saved for this exercise yet." : months == 0 ? "No sets for this yet." : "No sets for this in the last \(periodName).")
                    .font(.subheadline).foregroundStyle(DashboardStyle.secondary)
                    .frame(maxWidth: .infinity, minHeight: 184)
            } else {
                TrendPlot(points: plotted, color: accent.accent, unit: unit, label: "\(name), \(selection)", height: 200)
                    // Redraws in place. With Reduce Motion the old chart fades out as the new one fades in.
                    .reshapes("\(shownKey)|\(mode.rawValue)|\(selection)|\(months)|\(load ?? 0)", reduce: reduceMotion)
            }
            periodPicker
            if let best {
                Divider()
                AdaptiveRow(spacing: 10) {
                    Figure(label: "Best", value: "\(format(best)) \(shortUnit(unit))", number: best)
                    Figure(label: "Sessions", value: sessions.formatted(), number: Double(sessions))
                    if let first = plotted.first, let last = plotted.last, plotted.count > 1 {
                        Figure(label: "Change", value: "\(signed(last.value - first.value)) \(shortUnit(unit))", number: last.value - first.value)
                    }
                }
            }
        }
        .animation(Motion.period(reduceMotion), value: "\(readKey ?? "")|\(selection)|\(months)|\(load ?? 0)")
    }

    private func changeInWords(_ fraction: Double) -> String {
        let amount = abs(fraction).formatted(.percent.precision(.fractionLength(1)))
        if fraction == 0 { return "No change in \(periodName)" }
        return "\(fraction > 0 ? "Up" : "Down") \(amount) \(months == 0 ? "since you started" : "in \(periodName)")"
    }

    /// The set behind the latest number, or its date if it isn't from one set.
    private func source(_ metric: String, last: TrendPoint, load: Double?) -> String {
        let day = last.date.formatted(.australian.day().month(.abbreviated))
        if metric == "Reps at load", let load { return "At \(load.kilogramText) kg on \(day)" }
        if metric == "Weekly frequency" { return "Week of \(day)" }
        guard let set = LeadingSet.of(lastSets, metric: metric, formula: Appearance.shared.custom.formula) else { return "Latest, \(day)" }
        return "\(set.detail) on \(day)"
    }

    private func metricMenu(_ mode: ExerciseMetric, selection: String) -> some View {
        Menu {
            Picker("Show", selection: Binding(get: { selection }, set: { metric = $0 })) {
                ForEach(choicesOfMetric(mode), id: \.self) { Text($0).tag($0) }
            }
        } label: {
            HStack(spacing: 4) {
                Text(selection)
                Image(systemName: "chevron.up.chevron.down").font(.footnote.weight(.semibold)).accessibilityHidden(true)
            }
            .font(.subheadline.weight(.semibold)).foregroundStyle(accent.accent)
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel("Shown on the chart: \(selection)")
        .accessibilityIdentifier("stats.metric")
    }

    @ViewBuilder
    private var periodPicker: some View {
        if textSize.isAccessibilitySize {
            Menu {
                Picker("Period", selection: $months) {
                    ForEach([1, 3, 6, 12, 0], id: \.self) { Text(periodName($0).capitalizedFirst).tag($0) }
                }
            } label: {
                AdaptiveRow(spacing: 2, alignment: .firstTextBaseline) {
                    Text("Period").foregroundStyle(DashboardStyle.secondary)
                    Text(periodName.capitalizedFirst).fontWeight(.semibold).foregroundStyle(accent.accent)
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            .accessibilityIdentifier("stats.period")
        } else {
            Picker("Period", selection: $months) {
                ForEach([1, 3, 6, 12, 0], id: \.self) { value in
                    Text(periodLabel(value)).accessibilityLabel(periodName(value)).tag(value)
                }
            }
            .pickerStyle(.segmented)
        }
    }

    /// Less assistance is an improvement. More is for everything else.
    private func improved(_ change: Double, metric: String) -> Bool { metric == "Least assistance" ? change < 0 : change > 0 }

    private func signed(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...1)).sign(strategy: .always(includingZero: false))).withMinusSigns
    }

    private func shortUnit(_ unit: String) -> String {
        switch unit {
        case "kg·reps", "sessions", "reps": return ""
        case "× body weight": return "×"
        case "s": return "s"
        default: return "kg"
        }
    }

    private var periodName: String { periodName(months) }

    private func periodName(_ months: Int) -> String {
        months == 0 ? "all time" : months == 12 ? "12 months" : "\(months) \(months == 1 ? "month" : "months")"
    }

    private func format(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...2)))
    }

    @ViewBuilder private func formula(for metric: String) -> some View {
        switch metric {
        case "Estimated 1RM": Text(Appearance.shared.custom.formula.explanation)
        case "Relative strength": Text("Heaviest working load divided by your most recent weigh-in at or before the workout.")
        case "Volume", "Added-load volume": Text("Sum of external kg × reps across completed sets. Warm-ups excluded.")
        case "Heaviest single": Text("The heaviest completed one-rep set in each session.")
        case "Weekly frequency": Text("Sessions with working sets of this exercise, grouped by week.")
        default: EmptyView()
        }
    }

    private func unit(for metric: String) -> String {
        switch metric {
        case "Longest hold": return "s"
        case "Weekly frequency": return "sessions"
        case "Reps", "Reps at load": return "reps"
        case "Volume", "Added-load volume": return "kg·reps"
        case "Relative strength": return "× body weight"
        // The menu above says what kind of weight it is.
        default: return "kg"
        }
    }

    private func value(_ row: ExerciseSummary, metric: String) -> Double? {
        switch metric {
        case "Longest hold", "Reps": return row.reps
        case "Estimated 1RM": return Appearance.shared.custom.formula.value(epley: row.estimatedMax, brzycki: row.brzyckiMax)
        case "Heaviest single": return row.heaviestSingle
        case "Least assistance": return row.lightestKilograms
        case "Volume", "Added-load volume": return row.volume
        case "Relative strength":
            let index = ChartLookup.lowerBound(count: weights.count) { weights[$0].recordedAt <= row.startedAt }
            guard index < weights.count, weights[index].kilograms > 0 else { return nil }
            return row.weight / weights[index].kilograms
        default: return row.weight
        }
    }
}

private struct StatsExercisePicker: View {
    let choices: [String]
    let names: [String: String]
    let selected: String
    let choose: (String) -> Void
    @Bindable private var store = Appearance.shared
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    var body: some View {
        NavigationStack {
            ThemedList {
              ForEach(choices.filter { search.isEmpty || names[$0, default: $0].localizedCaseInsensitiveContains(search) }, id: \.self) { key in
                Button {
                    choose(key)
                } label: {
                    HStack {
                        Text(names[key, default: key]).foregroundStyle(Color.primary)
                        Spacer()
                        if store.custom.pinned.contains(key) {
                            Image(systemName: "pin.fill").font(.footnote).foregroundStyle(DashboardStyle.secondary).accessibilityLabel("Pinned")
                        }
                        if selected == key { Image(systemName: "checkmark").accessibilityHidden(true) }
                    }
                }
                .accessibilityAddTraits(selected == key ? .isSelected : [])
                .swipeActions(edge: .trailing) {
                    let pinned = store.custom.pinned.contains(key)
                    Button(pinned ? "Unpin" : "Pin", systemImage: pinned ? "pin.slash" : "pin") {
                        if pinned { store.custom.pinned.removeAll { $0 == key } } else { store.custom.pinned.append(key) }
                    }
                    .tint(DashboardStyle.accent)
                }
                .accessibilityIdentifier("stats.exercise." + key)
              }
            }
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Exercise name")
            .navigationTitle("Choose exercise")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
    }
}

struct MuscleSets {
    var direct = 0
    var indirect = 0
    var sessions = Set<UUID>()

    /// Reference version that decodes workouts. Kept for tests.
    static func totals(_ workouts: [WorkoutSession], interval: DateInterval) -> [String: MuscleSets] {
        var result: [String: MuscleSets] = [:]
        for session in workouts where session.finishedAt != nil && session.startedAt >= interval.start && session.startedAt < interval.end {
            for exercise in (try? session.exercises()) ?? [] {
                guard let entry = ExerciseCatalogue.byID[exercise.key] else { continue }
                let count = exercise.sets.filter { $0.completedAt != nil && $0.canComplete && $0.kind != .warmUp }.count
                add(count, entry: entry, session: session.id, to: &result)
            }
        }
        return result
    }

    /// The same totals from summary rows, without decoding any workout.
    static func totals(summaries: [ExerciseSummary], interval: DateInterval) -> [String: MuscleSets] {
        var result: [String: MuscleSets] = [:]
        for row in summaries where row.startedAt >= interval.start && row.startedAt < interval.end {
            guard let entry = ExerciseCatalogue.byID[row.exerciseKey] else { continue }
            add(row.setCount, entry: entry, session: row.sessionID, to: &result)
        }
        return result
    }

    private static func add(_ count: Int, entry: CatalogueEntry, session: UUID, to result: inout [String: MuscleSets]) {
        guard count > 0 else { return }
        for muscle in Set(entry.primary) {
            result[muscle, default: MuscleSets()].direct += count
            result[muscle, default: MuscleSets()].sessions.insert(session)
        }
        for muscle in Set(entry.secondary).subtracting(entry.primary) {
            result[muscle, default: MuscleSets()].indirect += count
            result[muscle, default: MuscleSets()].sessions.insert(session)
        }
    }
}

enum TrainingWeek {
    static let targetPreference = "nextSetWeeklyMuscleTargets"

    static func targets(_ stored: Data) -> [String: Int] {
        (try? JSONDecoder().decode([String: Int].self, from: stored)) ?? [:]
    }

    /// Weeks start on Monday unless Home layout says Sunday.
    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = Appearance.shared.custom.weekStartsSunday ? 1 : 2
        return calendar
    }

    static func frequency(_ history: [StrengthPoint], calendar: Calendar = TrainingWeek.calendar) -> [TrendPoint] {
        let weeks = Dictionary(grouping: history) {
            calendar.dateInterval(of: .weekOfYear, for: $0.date)?.start ?? $0.date
        }
        let starts = weeks.keys.sorted()
        var points: [TrendPoint] = []
        for start in starts {
            if let last = points.last,
               let next = calendar.date(byAdding: .weekOfYear, value: 1, to: last.date),
               next < start,
               let previous = calendar.date(byAdding: .weekOfYear, value: -1, to: start) {
                points.append(TrendPoint(date: next, value: 0))
                if previous > next { points.append(TrendPoint(date: previous, value: 0)) }
            }
            points.append(TrendPoint(date: start, value: Double(weeks[start]?.count ?? 0)))
        }
        return points
    }
}

struct MuscleSummary: View {
    @Environment(\.modelContext) private var context
    @AppStorage(TrainingWeek.targetPreference) private var storedTargets = Data()
    @State private var date = Date.now
    @State private var totals: [String: MuscleSets] = [:]
    /// The first week has been read. After that, bars move from one week to another.
    @State private var loaded = false
    @State private var unreadable = false
    @State private var attempt = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(date: Date = .now) {
        _date = State(initialValue: date)
    }

    private var targets: [String: Int] { TrainingWeek.targets(storedTargets) }

    var body: some View {
        let muscles = Set(totals.keys).union(targets.keys).sorted()
        ThemedList {
            Section {
                DatePicker("Week containing", selection: $date, displayedComponents: .date)
            }
            if unreadable {
                ReadFailure(what: "this week’s sets") { attempt += 1 }
            } else {
                Section {
                    if muscles.isEmpty {
                        Text("No sets from the exercise list, and no targets, for this week.").foregroundStyle(DashboardStyle.secondary)
                    }
                    ForEach(muscles, id: \.self) { muscle in
                        NavigationLink {
                            MuscleTrend(muscle: muscle, through: date)
                        } label: {
                            row(muscle, total: totals[muscle] ?? MuscleSets())
                        }
                    }
                } footer: {
                    Note("Sets count for each main muscle. Indirect sets are an estimate. Your own exercises have no muscle groups, so they aren’t counted.")
                }
            }
            Section {
                NavigationLink("Edit weekly targets") { MuscleTargetEditor(storedTargets: $storedTargets) }
            }
        }
        .navigationTitle("Weekly muscle sets")
        .task(id: [date.timeIntervalSince1970, Double(DataRevision.shared.value), Double(attempt)]) {
            guard let interval = TrainingWeek.calendar.dateInterval(of: .weekOfYear, for: date) else { return }
            do {
                let read = MuscleSets.totals(summaries: try SummaryTable.rows(in: interval, context: context), interval: interval)
                withAnimation(loaded ? Motion.period(reduceMotion) : nil) { totals = read }
                loaded = true
                unreadable = false
            } catch { unreadable = true }
        }
    }

    private func row(_ muscle: String, total: MuscleSets) -> some View {
        let sessions = total.sessions.count
        return VStack(alignment: .leading, spacing: 4) {
            Text(ExerciseCatalogue.label(muscle)).font(.headline)
            Text("\(total.direct) direct, \(total.indirect) indirect, \(sessions) \(sessions == 1 ? "session" : "sessions")")
                .font(.subheadline).foregroundStyle(DashboardStyle.secondary).numeric().rolls(Double(total.direct))
            if let target = targets[muscle], target > 0 {
                let met = total.direct >= target
                HStack(spacing: 4) {
                    if met { Image(systemName: "checkmark").accessibilityHidden(true) }
                    Text("\(total.direct) of \(target) direct sets").numeric().rolls(Double(total.direct))
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(met ? DashboardStyle.highlightColour : DashboardStyle.secondary)
                ShareBar(share: Double(total.direct) / Double(target), colour: met ? DashboardStyle.highlightColour : DashboardStyle.secondary,
                         height: 5)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct MuscleTrend: View {
    let muscle: String
    let through: Date
    @Environment(\.modelContext) private var context
    @Environment(\.appAccent) private var accent
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var weeks: [WeekTotal] = []
    @State private var unreadable = false

    struct WeekTotal: Identifiable {
        let start: Date
        let direct: Int
        let indirect: Int
        var id: Date { start }
    }

    var body: some View {
        ScrollView {
            if unreadable {
                ReadFailure(what: "these sets") { load() }.padding(16)
            } else { Panel {
                DashboardHeading(title: "Sets per week")
                trendChart
                Text("Indirect sets are an estimate, from exercises that use this muscle less.")
                    .font(.footnote).foregroundStyle(DashboardStyle.secondary)
            }
            .padding(16) }
        }
        .background(DashboardStyle.canvas)
        .navigationTitle(ExerciseCatalogue.label(muscle))
        .task(id: DataRevision.shared.value) { load() }
    }

    private var trendChart: some View {
        let axisDates: [Date] = weeks.enumerated().compactMap { index, week in
            index.isMultiple(of: textSize.isAccessibilitySize ? 4 : 2) ? week.start : nil
        }
        return Chart(weeks) { week in
            BarMark(x: .value("Week", week.start, unit: .weekOfYear), y: .value("Sets", week.direct))
                .foregroundStyle(by: .value("Set type", "Direct"))
            BarMark(x: .value("Week", week.start, unit: .weekOfYear), y: .value("Sets", week.indirect))
                .foregroundStyle(by: .value("Set type", "Indirect"))
        }
        .chartForegroundStyleScale(["Direct": accent.accent, "Indirect": DayColour.violet.colour])
        .chartXAxis {
            AxisMarks(values: axisDates) { value in
                AxisGridLine().foregroundStyle(DashboardStyle.border)
                if let date = value.as(Date.self) {
                    AxisValueLabel { Text(date, format: .dateTime.day().month(.abbreviated)).foregroundStyle(DashboardStyle.secondary) }
                }
            }
        }
        .chartTextSize()
        .frame(height: 210)
    }

    /// One fetch for all eight weeks, then sorted into weeks.
    private func load() {
        let calendar = TrainingWeek.calendar
        let intervals: [DateInterval] = (-7...0).compactMap { offset in
            guard let date = calendar.date(byAdding: .weekOfYear, value: offset, to: through) else { return nil }
            return calendar.dateInterval(of: .weekOfYear, for: date)
        }
        guard let first = intervals.first, let last = intervals.last else { return }
        guard let rows = try? SummaryTable.rows(in: DateInterval(start: first.start, end: last.end), context: context) else {
            unreadable = true
            return
        }
        unreadable = false
        weeks = intervals.map { week in
            let values = MuscleSets.totals(summaries: rows, interval: week)[muscle] ?? MuscleSets()
            return WeekTotal(start: week.start, direct: values.direct, indirect: values.indirect)
        }
    }
}

private struct MuscleTargetEditor: View {
    @Binding var storedTargets: Data
    @State private var search = ""
    private var targets: [String: Int] {
        (try? JSONDecoder().decode([String: Int].self, from: storedTargets)) ?? [:]
    }

    private var muscles: [String] {
        Set(ExerciseCatalogue.muscles).union(targets.keys).sorted()
    }

    var body: some View {
        ThemedForm {
            Section {
                ForEach(muscles.filter {
                    search.isEmpty || ExerciseCatalogue.label($0).localizedCaseInsensitiveContains(search)
                }, id: \.self) { muscle in
                    let label = ExerciseCatalogue.label(muscle)
                    Stepper(value: target(for: muscle), in: 0...50) {
                        ValueRow(label, value: targets[muscle]?.formatted() ?? "Off")
                    }
                }
            } footer: {
                Note("Targets count direct sets per week. Set a target to zero to turn it off.")
            }
        }
        .searchable(text: $search)
        .navigationTitle("Weekly targets")
    }

    private func target(for muscle: String) -> Binding<Int> {
        Binding {
            targets[muscle] ?? 0
        } set: { value in
            var updated = targets
            updated[muscle] = value == 0 ? nil : value
            if let encoded = try? JSONEncoder().encode(updated) { storedTargets = encoded }
        }
    }
}
