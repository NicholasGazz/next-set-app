import Charts
import SwiftUI
import SwiftData

struct OneRepMaxView: View {
    var body: some View { Rereadable { OneRepMaxTab() } }
}

/// A shape for each lift, so its line can be told apart without its colour.
struct LiftShape: ChartSymbolShape {
    let index: Int
    var perceptualUnitRect: CGRect { CGRect(x: 0, y: 0, width: 1, height: 1) }

    func path(in rect: CGRect) -> Path {
        func corners(_ points: [(CGFloat, CGFloat)]) -> Path {
            Path { path in
                path.addLines(points.map { CGPoint(x: rect.minX + $0.0 * rect.width, y: rect.minY + $0.1 * rect.height) })
                path.closeSubpath()
            }
        }
        switch index % 6 {
        case 0: return Path(ellipseIn: rect)
        case 1: return UnevenRoundedRectangle(topLeadingRadius: rect.width / 2, topTrailingRadius: rect.width / 2).path(in: rect)
        case 2: return Path(roundedRect: rect, cornerRadius: rect.width * 0.2)
        case 3: return corners([(0.5, 0), (1, 0.5), (0.5, 1), (0, 0.5)])
        case 4: return corners([(0.5, 0), (1, 1), (0, 1)])
        default: return corners([(0.25, 0), (0.75, 0), (1, 0.5), (0.75, 1), (0.25, 1), (0, 0.5)])
        }
    }
}

private struct OneRepMaxTab: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \OneRepMax.date) private var records: [OneRepMax]
    @Query(sort: \WeighIn.recordedAt, order: .reverse) private var weighIns: [WeighIn]
    @Environment(\.appAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.readAgain) private var readAgain
    @State private var adding = false
    @State private var selectedKey: String?
    @State private var editing: OneRepMax?
    @State private var deleting: OneRepMax?
    @State private var failed = false
    /// The lift whose best has just been beaten, and by how much.
    @State private var record: NewBest?

    private struct NewBest: Equatable {
        let key: String
        let gain: Double
    }

    private var lifts: [TrackedLift] { Appearance.shared.custom.lifts }

    private struct Point: Identifiable {
        let record: OneRepMax
        let lift: TrackedLift
        var id: UUID { record.id }
    }

    private var selected: TrackedLift? { lifts.first { $0.key == selectedKey } }

    private var plotted: [Point] {
        let byKey = Dictionary(lifts.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        return records.compactMap { row in
            guard let lift = byKey[row.exerciseKey], selectedKey == nil || selectedKey == lift.key else { return nil }
            return Point(record: row, lift: lift)
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: DashboardStyle.space(14)) {
                    if _records.fetchError != nil {
                        ReadFailure(what: "your 1RMs", retry: readAgain)
                    } else if records.isEmpty {
                        EmptyScreen(icon: "trophy", title: "No tested maxes",
                                    detail: "Log a one-rep max you’ve lifted. Estimates from your sets stay in Stats.") {
                            Button("Log 1RM") { adding = true }
                                .buttonStyle(DashboardAction())
                                .accessibilityIdentifier("1rm.log")
                        }
                    } else {
                        if !lifts.isEmpty { bestsPanel }
                        progressPanel
                        historyPanel
                    }
                }
                .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 16)
            }
            .background(DashboardStyle.canvas)
            .navigationTitle("1RM")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Log 1RM", systemImage: "plus") { adding = true } }
            }
            .sheet(isPresented: $adding) {
                OneRepMaxEditor(lift: selected, onNewBest: { key, gain in show(NewBest(key: key, gain: gain)) })
            }
            .sheet(item: $editing) { OneRepMaxEditor(record: $0) }
            .confirmationDialog("Delete this 1RM?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                                titleVisibility: .visible, presenting: deleting) { row in
                Button("Delete \(row.exerciseName) \(row.kilograms.kilogramText) kg", role: .destructive) {
                    if !OneRepMaxEditor.delete(row, in: context) { failed = true }
                }
            }
            .alert("Couldn’t delete 1RM", isPresented: $failed) { Button("OK") {} }
        }
        .sensoryFeedback(trigger: selectedKey) { _, _ in Appearance.shared.custom.haptics ? .selection : nil }
    }

    /// Lights the lift's row once the sheet is out of the way, then puts it back.
    private func show(_ best: NewBest) {
        withAnimation(Motion.landed(reduceMotion)) { record = best }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            if record == best { withAnimation(Motion.period(reduceMotion)) { record = nil } }
        }
    }

    /// Changes when a 1RM is logged, corrected or deleted, and not when another lift is chosen.
    private var logged: [[Double]] { records.map { [$0.date.timeIntervalSince1970, $0.kilograms] } }

    /// Each lift's best. Tapping one shows it alone on the chart and in the history.
    private var bestsPanel: some View {
        Panel(inset: 8) {
            VStack(spacing: 0) {
                ForEach(Array(lifts.enumerated()), id: \.element.id) { index, lift in
                    if index > 0 { Divider().padding(.horizontal, 8) }
                    liftRow(lift, index: index)
                }
            }
        }
    }

    private func best(_ lift: TrackedLift) -> OneRepMax? {
        records.filter { $0.exerciseKey == lift.key }.max { $0.kilograms < $1.kilograms }
    }

    private func ratio(_ record: OneRepMax) -> String {
        guard let weight = weighIns.first(where: { $0.recordedAt <= record.date && $0.kilograms > 0 }) else {
            return record.date.formatted(.australian(.abbreviated, .omitted))
        }
        return "\((record.kilograms / weight.kilograms).formatted(.number.precision(.fractionLength(2)))) × body weight"
    }

    private func liftRow(_ lift: TrackedLift, index: Int) -> some View {
        let best = best(lift)
        let isSelected = selectedKey == lift.key
        let beaten = record?.key == lift.key ? record : nil
        return Button {
            withAnimation(Motion.period(reduceMotion)) { selectedKey = isSelected ? nil : lift.key }
        } label: {
            HStack(spacing: 12) {
                LiftShape(index: index).fill(lift.shownColour).frame(width: 12, height: 12).accessibilityHidden(true)
                AdaptiveRow(spacing: 2, alignment: .center) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(lift.name).font(.body.weight(.semibold))
                        Text(beaten.map { "New best, up \($0.gain.kilogramText) kg" } ?? best.map(ratio) ?? "No tested max")
                            .font(.footnote.weight(beaten == nil ? .regular : .semibold)).numeric()
                            .foregroundStyle(beaten == nil ? DashboardStyle.secondary : DashboardStyle.highlightColour)
                            .contentTransition(.opacity)
                    }
                    .multilineTextAlignment(.leading)
                    FillingSpace()
                    Text(best.map { "\($0.kilograms.formatted()) kg" } ?? "–").font(.title3.weight(.bold)).numeric()
                        .rolls(best?.kilograms ?? 0)
                        .animation(Motion.landed(reduceMotion), value: best?.kilograms)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
            .frame(minHeight: 56)
            .background(isSelected || beaten != nil ? DashboardStyle.lit(accent) : Color.clear,
                        in: RoundedRectangle(cornerRadius: DashboardStyle.radius(12)))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(lift.name), \(best.map { "best \($0.kilograms.formatted()) kilograms, \(ratio($0))" } ?? "no tested max")")
        .accessibilityHint("Shows this lift alone")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("1rm.tile." + lift.key)
    }

    private var progressPanel: some View {
        let points = plotted
        return Panel {
            HeadingRow(title: "Progress") {
                if lifts.count > 1 {
                    Menu {
                        Picker("Lifts to show", selection: $selectedKey.animation(Motion.period(reduceMotion))) {
                            Text("All lifts").tag(nil as String?)
                            ForEach(lifts) { Text($0.name).tag(Optional($0.key)) }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(selected?.name ?? "All lifts")
                            Image(systemName: "chevron.up.chevron.down").font(.footnote.weight(.semibold)).accessibilityHidden(true)
                        }
                        .font(.subheadline.weight(.semibold)).foregroundStyle(accent.accent)
                        .frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityLabel("Lifts on the chart: \(selected?.name ?? "all")")
                    .accessibilityIdentifier("1rm.liftFilter")
                }
            }
            if points.isEmpty {
                Text(lifts.isEmpty ? "Choose the lifts for this tab in Settings, Stats and records."
                                   : "No tested max for \(selected?.name ?? "these lifts") yet.")
                    .font(.subheadline).foregroundStyle(DashboardStyle.secondary)
            } else {
                chart(points)
            }
            Button("Log 1RM") { adding = true }
                .buttonStyle(DashboardAction())
                .accessibilityIdentifier("1rm.log")
        }
    }

    private var historyPanel: some View {
        let shown = records.reversed().filter { selectedKey == nil || $0.exerciseKey == selectedKey }
        return VStack(alignment: .leading, spacing: 6) {
            HeadingRow(title: "History") {
                NavigationLink { OneRepMaxHistory() } label: {
                    Text("See all").font(.subheadline).foregroundStyle(accent.accent).frame(minWidth: 44, minHeight: 44, alignment: .trailing)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                .accessibilityLabel("See all 1RMs")
                .accessibilityIdentifier("1rm.history")
            }
            .padding(.horizontal, 4)
            if !shown.isEmpty {
                Panel(inset: 10) {
                    ForEach(Array(shown.prefix(5).enumerated()), id: \.element.id) { index, row in
                        if index > 0 { Divider() }
                        OneRepMaxRow(record: row, edit: { editing = row }, delete: { deleting = row })
                    }
                }
            }
        }
    }

    private func chart(_ points: [Point]) -> some View {
        let labels = lifts.map(\.name)
        let colours = lifts.map(\.shownColour)
        let low = points.map { $0.record.kilograms }.min() ?? 0
        let high = points.map { $0.record.kilograms }.max() ?? low
        let padding = max((high - low) * 0.14, high * 0.025, 0.1)
        let floor = max(0, low - padding)
        let visible = points.count > 360 ? lifts.flatMap { lift in
            ChartLookup.envelope(points.filter { $0.lift.key == lift.key }, limit: 120) { $0.record.kilograms }
        }.sorted { $0.record.date < $1.record.date } : points
        // Each line carries its name on its latest point, so there is no key to match colours against.
        let days = (points.map(\.record.date).max() ?? .now).timeIntervalSince(points.map(\.record.date).min() ?? .now) / 86_400
        // Within a few months, several labels can fall in the same month.
        let label: Date.FormatStyle = days > 330 ? .dateTime.month(.abbreviated).year(.twoDigits)
            : days > 120 ? .dateTime.month(.abbreviated) : .dateTime.day().month(.abbreviated)
        let ends = Set(lifts.compactMap { lift in visible.last { $0.lift.key == lift.key }?.id })
        return Chart(visible) { item in
            if selectedKey != nil {
                AreaMark(x: .value("Date", item.record.date),
                         yStart: .value("Baseline", floor), yEnd: .value("Weight (kg)", item.record.kilograms),
                         series: .value("Lift", item.lift.name))
                    .foregroundStyle(LinearGradient(colors: [item.lift.shownColour.opacity(0.25), item.lift.shownColour.opacity(0.03)],
                                                    startPoint: .top, endPoint: .bottom))
            }
            let isEnd = selectedKey == nil && ends.contains(item.id)
            // The lift's own shape, as in the list above. iOS 26 ignores custom shapes in a symbol scale.
            PointMark(x: .value("Date", item.record.date), y: .value("Weight (kg)", item.record.kilograms))
                .symbol {
                    LiftShape(index: lifts.firstIndex { $0.key == item.lift.key } ?? 0).fill(item.lift.shownColour)
                        .frame(width: isEnd ? 9 : 6, height: isEnd ? 9 : 6)
                }
                .accessibilityHidden(true)
            if isEnd {
                PointMark(x: .value("Date", item.record.date), y: .value("Weight (kg)", item.record.kilograms))
                    .symbolSize(0)
                    .accessibilityHidden(true)
                    .annotation(position: .top, alignment: .trailing, spacing: 8) {
                        Text(item.lift.name).font(.footnote.weight(.semibold)).foregroundStyle(item.lift.shownColour)
                    }
            }
            LineMark(x: .value("Date", item.record.date), y: .value("Weight (kg)", item.record.kilograms))
                .foregroundStyle(by: .value("Lift", item.lift.name))
                .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
        }
        .chartForegroundStyleScale(domain: labels, range: colours)
        .chartYScale(domain: floor...(high + padding * 1.6))
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) {
                AxisGridLine(stroke: StrokeStyle(dash: [4, 4])).foregroundStyle(DashboardStyle.border)
                AxisValueLabel().foregroundStyle(DashboardStyle.secondary)
            }
        }
        .chartLegend(.hidden)
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: textSize.isAccessibilitySize ? 2 : 3)) { value in
                if let date = value.as(Date.self) {
                    AxisValueLabel(anchor: .topTrailing) {
                        Text(date, format: label)
                            .foregroundStyle(DashboardStyle.secondary).fixedSize()
                    }
                }
            }
        }
        .accessibilityLabel("Tested one-rep max progress in kilograms")
        .chartTextSize()
        .modifier(ChartInspection(points: points.map {
            InspectionPoint(date: $0.record.date, value: $0.record.kilograms, label: "\($0.lift.name), tested 1RM")
        }, unit: "kg", height: 205))
        // Redraws in place. With Reduce Motion the old chart fades out as the new one fades in.
        .reshapes("\(selectedKey ?? "")|\(logged)", reduce: reduceMotion)
        .animation(Motion.landed(reduceMotion), value: logged)
    }
}

private struct OneRepMaxRow: View {
    let record: OneRepMax
    let edit: () -> Void
    let delete: () -> Void

    var body: some View {
        Button(action: edit) {
            HStack(spacing: 10) {
                AdaptiveRow(spacing: 2, alignment: .center) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(record.exerciseName).font(.body.weight(.semibold))
                        Text(record.date.formatted(.australian(.abbreviated, .omitted))).font(.footnote).foregroundStyle(DashboardStyle.secondary)
                    }
                    .multilineTextAlignment(.leading)
                    FillingSpace()
                    Text("\(record.kilograms.kilogramText) kg").font(.body.weight(.semibold)).numeric()
                }
                Spacer(minLength: 0)
                Chevron()
            }
            .padding(.horizontal, 6)
            .frame(minHeight: 44).contentShape(Rectangle())
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(PressStyle())
        .contextMenu {
            Button("Edit", systemImage: "pencil", action: edit)
            Button("Delete", systemImage: "trash", role: .destructive, action: delete)
        }
        .accessibilityHint("Edits this 1RM. Touch and hold to delete it.")
        .accessibilityAction(named: "Delete", delete)
    }
}

private struct OneRepMaxHistory: View {
    var body: some View { Rereadable { OneRepMaxList() } }
}

private struct OneRepMaxList: View {
    @Environment(\.readAgain) private var readAgain
    @Environment(\.modelContext) private var context
    @Query(sort: \OneRepMax.date, order: .reverse) private var records: [OneRepMax]
    @State private var editing: OneRepMax?
    @State private var deleting: OneRepMax?
    @State private var failed = false

    var body: some View {
        let groups = Dictionary(grouping: records, by: \.exerciseKey)
        ThemedList {
            if _records.fetchError != nil {
                ReadFailure(what: "your 1RMs", retry: readAgain).listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
            } else if records.isEmpty {
                Text("Log a tested one-rep max to start your record.").foregroundStyle(DashboardStyle.secondary)
            }
            ForEach(groups.keys.sorted(), id: \.self) { key in
                if let rows = groups[key], let name = rows.first?.exerciseName {
                    Section(heading: name) {
                        ForEach(rows) { row in
                            Button {
                                editing = row
                            } label: {
                                ValueRow(row.date.formatted(.australian(.abbreviated, .omitted)),
                                               value: "\(row.kilograms.kilogramText) kg")
                                    .foregroundStyle(.primary)
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button("Delete", systemImage: "trash", role: .destructive) { deleting = row }
                                Button("Edit", systemImage: "pencil") { editing = row }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("1RM history")
        .sheet(item: $editing) { OneRepMaxEditor(record: $0) }
        .confirmationDialog("Delete this 1RM?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible, presenting: deleting) { row in
            Button("Delete \(row.kilograms.kilogramText) kg", role: .destructive) {
                if !OneRepMaxEditor.delete(row, in: context) { failed = true }
            }
        }
        .alert("Couldn’t delete 1RM", isPresented: $failed) { Button("OK") {} }
    }
}

struct OneRepMaxEditor: View {
    let record: OneRepMax?
    /// The lift, and how far its old best was beaten.
    let onNewBest: (String, Double) -> Void
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var picking = false
    @State private var exercise: String?
    @State private var exerciseID: String?
    @State private var date: Date
    @State private var input: String
    @State private var failed = false
    @FocusState private var typing: Bool
    @Query(sort: \OneRepMax.kilograms, order: .reverse) private var records: [OneRepMax]

    init(record: OneRepMax? = nil, lift: TrackedLift? = nil, onNewBest: @escaping (String, Double) -> Void = { _, _ in }) {
        self.record = record
        self.onNewBest = onNewBest
        if let record {
            _exercise = State(initialValue: record.exerciseName)
            _exerciseID = State(initialValue: ExerciseCatalogue.byID[record.exerciseKey] != nil ? record.exerciseKey : nil)
            _date = State(initialValue: record.date)
            _input = State(initialValue: record.kilograms.kilogramText)
        } else {
            let catalogued = lift.flatMap { ExerciseCatalogue.byID[$0.key] }
            _exercise = State(initialValue: catalogued?.name ?? lift?.name)
            _exerciseID = State(initialValue: catalogued?.id)
            _date = State(initialValue: .now)
            _input = State(initialValue: "")
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    VStack(spacing: 4) {
                        BigNumberField(text: $input, label: "Weight in kilograms", focus: $typing)
                        if record == nil, let best = currentBest {
                            Text("Current best \(best.kilograms.formatted()) kg, \(best.date.formatted(.australian.day().month(.abbreviated)))")
                                .font(.subheadline).foregroundStyle(DashboardStyle.secondary).numeric()
                        }
                    }
                    Panel(inset: 10) {
                        Button { picking = true } label: {
                            HStack {
                                Text("Lift").foregroundStyle(Color.primary)
                                Spacer(minLength: 12)
                                Text(exercise ?? "Choose").multilineTextAlignment(.trailing)
                            }
                            .frame(minHeight: 34).contentShape(Rectangle())
                        }
                        .accessibilityIdentifier("1rm.chooseLift")
                        Divider()
                        DatePicker("Date", selection: $date, in: ...Date.now, displayedComponents: .date)
                    }
                    Button(record == nil ? "Save 1RM" : "Save changes") { save() }
                        .buttonStyle(DashboardAction())
                        .disabled(exercise == nil || LoggedSet(weight: input).kilograms == nil)
                        .accessibilityIdentifier("1rm.save")
                }
                .padding(16)
            }
            .background(DashboardStyle.canvas)
            .onAppear { typing = true }
            .navigationTitle(record == nil ? "Log 1RM" : "Edit 1RM")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .sheet(isPresented: $picking) {
                ExercisePicker { name, entry in
                    exercise = name
                    exerciseID = entry?.id
                }
            }
            .alert("Couldn’t save 1RM", isPresented: $failed) { Button("OK") {} }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        // Otherwise iOS 26 shows its own colour below the page.
        .presentationBackground(DashboardStyle.canvas)
    }

    private var currentBest: OneRepMax? {
        guard let exercise else { return nil }
        let key = ExerciseCatalogue.key(exercise, id: exerciseID)
        return records.first { $0.exerciseKey == key }
    }

    /// How far a newly logged max beats the best before it. Nil for the first one, which has nothing to beat.
    static func gain(_ kilograms: Double, over best: Double?) -> Double? {
        best.flatMap { kilograms > $0 ? kilograms - $0 : nil }
    }

    private func save() {
        guard let exercise, let kg = LoggedSet(weight: input).kilograms else { return }
        let key = ExerciseCatalogue.key(exercise, id: exerciseID)
        let gain = record == nil ? Self.gain(kg, over: currentBest?.kilograms) : nil
        if let record {
            record.exerciseKey = key
            record.exerciseName = exercise
            record.date = date
            record.kilograms = kg
        } else {
            context.insert(OneRepMax(exerciseKey: key, exerciseName: exercise, date: date, kilograms: kg))
        }
        do {
            try context.save()
            if let gain {
                Haptic.finish()
                onNewBest(key, gain)
            } else {
                Haptic.tap()
            }
            dismiss()
        } catch {
            context.rollback()
            failed = true
        }
    }

    static func delete(_ record: OneRepMax, in context: ModelContext) -> Bool {
        context.delete(record)
        do {
            try context.save()
            return true
        } catch {
            context.rollback()
            return false
        }
    }
}
