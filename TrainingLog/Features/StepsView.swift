import Charts
import SwiftData
import SwiftUI

/// Asks for Apple Health, in the steps panel's place.
struct HealthConnectPanel: View {
    var body: some View {
        Panel {
            DashboardHeading(title: "Steps")
            Text("Connect Apple Health to see your steps here, next to your weight. \(AppEdition.isBesideNextSet ? "Weigh-ins stay here unless you turn on sending in Settings." : "Your weigh-ins will go to Health by themselves too.")")
                .font(.subheadline).foregroundStyle(DashboardStyle.secondary)
            HealthConnectButton().buttonStyle(DashboardAction(primary: false))
        }
    }
}

struct HealthConnectButton: View {
    @Environment(\.modelContext) private var context
    @State private var connecting = false
    @State private var problem: String?

    var body: some View {
        Button("Connect Apple Health", systemImage: "heart") {
            connecting = true
            Task {
                do { try await HealthLink.shared.connect(in: context) } catch { problem = error.localizedDescription }
                connecting = false
            }
        }
        .disabled(connecting)
        .accessibilityIdentifier("health.connect")
        .alert("Couldn’t connect Apple Health", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK") {}
        } message: { Text(problem ?? "") }
    }
}

/// Whether the latest weigh-in has reached Apple Health.
struct HealthWeightStatus: View {
    let latest: WeighIn
    @Environment(\.modelContext) private var context
    @Query private var waiting: [HealthWeightChange]
    @AppStorage(HealthWeights.connectedKey) private var connected = false
    @AppStorage(HealthWeights.sendKey) private var sendWeighIns = HealthWeights.sendsByDefault
    @State private var problem: String?
    @Environment(\.appAccent) private var accent

    var body: some View {
        if connected && sendWeighIns {
            if waiting.isEmpty {
                if HealthWeights.isManaged(latest.id) {
                    HStack(spacing: 5) {
                        Image(systemName: "checkmark").accessibilityHidden(true)
                        Text("In Apple Health")
                    }
                    .font(.subheadline.weight(.semibold)).foregroundStyle(DashboardStyle.highlightColour)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("physique.healthStatus")
                }
            } else if HealthLink.shared.sending {
                Text("Sending to Apple Health…").font(.footnote).foregroundStyle(DashboardStyle.secondary)
            } else {
                Button { tryAgain() } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "clock").foregroundStyle(DashboardStyle.caution).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(text).foregroundStyle(DashboardStyle.secondary)
                            Text("Try again").fontWeight(.semibold).foregroundStyle(accent.accent)
                        }
                        .multilineTextAlignment(.leading)
                    }
                    .font(.footnote).frame(minHeight: 44).contentShape(Rectangle())
                    .accessibilityElement(children: .combine)
                }
                .buttonStyle(PressStyle())
                .alert("Not in Apple Health yet", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                    Button("OK") {}
                } message: { Text(problem ?? "") }
            }
        }
    }

    private var text: String {
        waiting.contains { $0.weighInID == latest.id } ? "Not in Apple Health yet" : "An earlier change isn’t in Apple Health yet"
    }

    private func tryAgain() {
        Task {
            await HealthLink.shared.sendWaiting(in: context, asked: true)
            problem = HealthLink.shared.problem
        }
    }
}

/// Steps from Apple Health, by themselves or above the same days' weigh-ins. Nothing here is stored.
struct StepsPanel: View {
    private struct Request: Equatable {
        let range: StepRange
        let page: Int
        let active: Bool
    }

    private struct Loaded {
        let range: StepRange
        let page: Int
        let steps: [Date: Double]
    }

    let weights: [WeighIn]
    @Environment(\.appAccent) private var accent
    @Environment(\.scenePhase) private var scenePhase
    @State private var range = StepRange.week
    @State private var page = 0
    @State private var withWeight = false
    @State private var selected: Int?
    @State private var loaded: Loaded?
    @State private var today: Double?
    @State private var problem: String?
    /// The hint goes once a value has been read on any chart.
    @AppStorage("chartReadOnce") private var used = false
    @ScaledMetric(relativeTo: .caption2) private var axisWidth: CGFloat = 38
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var highlight: Color { DashboardStyle.highlightColour }
    /// The same colour as the body weight graph.
    private var weightColour: Color { accent.accent }

    /// Drawn from what has been read, so the dates and the bars always belong together.
    private var history: StepHistory? {
        loaded.map { loaded in
            StepHistory(loaded.range, page: loaded.page, steps: loaded.steps,
                        weights: weights.map { (date: $0.recordedAt, kg: $0.kilograms) })
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HeadingRow(title: "Steps", alignment: .firstTextBaseline) {
                Text("Apple Health").font(.footnote).foregroundStyle(DashboardStyle.secondary)
            }
            .padding(.horizontal, 4)
            Panel {
                if let history {
                    AdaptiveRow(spacing: 12) {
                        Figure(label: "Today so far", value: today.map(StepHistory.count) ?? "–", number: today ?? 0)
                        Figure(label: "Daily average", value: history.average.map(StepHistory.count) ?? "–", number: history.average ?? 0)
                    }
                    if history.isEmpty {
                        Text("Health has no steps for these days. If it should, open the Health app, tap your picture, then Apps, then \(AppEdition.name), and turn Steps on.")
                            .font(.subheadline).foregroundStyle(DashboardStyle.secondary)
                    } else {
                        graphs(history)
                    }
                    pages(history)
                    Picker("Time shown", selection: $range) {
                        ForEach(StepRange.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    Toggle("Show weight above steps", isOn: $withWeight.animation(Motion.period(reduceMotion))).font(.subheadline)
                        .accessibilityIdentifier("physique.stepsWithWeight")
                } else if let problem {
                    Text("Couldn’t read your steps").font(.headline)
                    Text(problem).font(.subheadline).foregroundStyle(DashboardStyle.secondary)
                    Button("Try again") { Task { await load() } }.buttonStyle(DashboardAction(primary: false))
                } else {
                    ProgressView("Reading your steps…").frame(maxWidth: .infinity, minHeight: 120)
                }
            }
        }
        .sensoryFeedback(.selection, trigger: selected) { _, new in new != nil && Appearance.shared.custom.haptics }
        .sensoryFeedback(.selection, trigger: range) { _, _ in Appearance.shared.custom.haptics }
        .onChange(of: selected) { if selected != nil { used = true } }
        .task(id: Request(range: range, page: page, active: scenePhase == .active)) {
            if scenePhase == .active { await load() }
        }
        .onChange(of: range) {
            page = 0
            selected = nil
        }
        .onChange(of: page) { selected = nil }
    }

    private func load() async {
        let range = range, page = page
        do {
            let steps = try await HealthLink.shared.steps(in: StepHistory.dates(range, page: page))
            let day = Calendar.current.startOfDay(for: .now)
            let now = page == 0 ? steps : try await HealthLink.shared.steps(in: StepHistory.dates(.week, page: 0))
            guard !Task.isCancelled else { return }
            withAnimation(loaded == nil ? nil : Motion.period(reduceMotion)) {
                today = now[day]
                loaded = Loaded(range: range, page: page, steps: steps)
                problem = nil
            }
        } catch {
            guard !Task.isCancelled else { return }
            loaded = nil
            problem = error.localizedDescription
        }
    }

    private func pages(_ history: StepHistory) -> some View {
        HStack {
            Button { page += 1 } label: { arrow("chevron.left", alignment: .leading) }
                .disabled(!history.hasEarlier)
                .accessibilityLabel("Earlier")
            Spacer()
            Text(dates(history.bars.first?.start, history.bars.last?.end)).font(.subheadline.weight(.semibold))
            Spacer()
            Button { page -= 1 } label: { arrow("chevron.right", alignment: .trailing) }
                .disabled(page == 0)
                .accessibilityLabel("Later")
        }
    }

    private func arrow(_ name: String, alignment: Alignment) -> some View {
        Image(systemName: name).font(.body.weight(.semibold))
            .frame(width: 44, height: 44, alignment: alignment).contentShape(Rectangle())
    }

    private func dates(_ start: Date?, _ end: Date?) -> String {
        guard let start, let end else { return "" }
        return (start..<end).formatted(.interval.day().month(.abbreviated).locale(.australian))
    }

    // MARK: Graphs

    @ViewBuilder
    private func graphs(_ history: StepHistory) -> some View {
        let weekly = history.range == .halfYear
        let picked = selected.flatMap { history.bars.indices.contains($0) ? history.bars[$0] : nil }
        if withWeight {
            title(weekly ? "Weight in kg, weekly average" : "Weight in kg", colour: weightColour)
            if history.weightTicks.isEmpty {
                Text("No weigh-ins on these days.").font(.footnote).foregroundStyle(DashboardStyle.secondary)
            } else {
                weightGraph(history)
            }
        }
        if withWeight || weekly { title(weekly ? "Steps a day, weekly average" : "Steps", colour: highlight) }
        stepsGraph(history)
        if let picked {
            Text(describe(picked, weekly: weekly)).font(.footnote).numeric()
                .accessibilityIdentifier("physique.selectedSteps")
        } else {
            let parts = [history.range == .week ? "Thousands of steps." : nil,
                         history.bars.contains { $0.isToday } ? "Today isn’t over." : nil,
                         used ? nil : "Touch the chart to read a \(weekly ? "week" : "day")."].compactMap { $0 }
            if !parts.isEmpty { Text(parts.joined(separator: " ")).font(.footnote).foregroundStyle(DashboardStyle.secondary) }
        }
        if withWeight {
            Divider()
            VStack(alignment: .leading, spacing: 4) {
                Text(history.trendTitle).font(.subheadline.weight(.semibold))
                Text(history.trendText).font(.footnote).foregroundStyle(DashboardStyle.secondary)
            }
            .accessibilityElement(children: .combine)
        }
    }

    private func title(_ text: String, colour: Color) -> some View {
        HStack(spacing: 7) {
            RoundedRectangle(cornerRadius: 3).fill(colour).frame(width: 10, height: 10).accessibilityHidden(true)
            Text(text).font(.footnote.weight(.semibold))
        }
    }

    private func describe(_ bar: StepHistory.Bar, weekly: Bool) -> String {
        var parts = [weekly ? dates(bar.start, bar.end)
                        : bar.end.formatted(.australian.weekday(.abbreviated).day().month(.abbreviated)) + (bar.isToday ? " (today so far)" : "")]
        parts.append(bar.steps.map { "\(StepHistory.count($0)) steps\(weekly ? " a day" : "")" } ?? "no steps")
        if withWeight { parts.append(bar.kilograms.map { "\($0.formatted(.number.precision(.fractionLength(1)))) kg" } ?? "no weigh-in") }
        return parts.joined(separator: ", ")
    }

    private func stepsGraph(_ history: StepHistory) -> some View {
        let half = history.range == .week ? 0.33 : 0.42
        let labels = history.labelled()
        return Chart {
            ForEach(history.bars, id: \.fromEnd) { bar in
                if let steps = bar.steps {
                    RectangleMark(xStart: .value("Start", Double(bar.id) - half), xEnd: .value("End", Double(bar.id) + half),
                                  yStart: .value("From", 0.0), yEnd: .value("Steps", steps))
                        .cornerRadius(3)
                        .foregroundStyle(highlight.opacity(shade(bar)))
                        .annotation(position: .top, spacing: 4) {
                            // A week has room for its numbers, so nothing has to be read off an axis.
                            if history.range == .week {
                                Text((steps / 1000).formatted(.number.precision(.fractionLength(1))))
                                    .font(.caption.weight(.semibold)).numeric().dynamicTypeSize(...DynamicTypeSize.xxLarge)
                            }
                        }
                        .accessibilityLabel(describe(bar, weekly: history.range == .halfYear))
                }
            }
            line()
        }
        .chartXScale(domain: -0.5...(Double(history.bars.count) - 0.5))
        .chartYScale(domain: 0...history.top * (history.range == .week ? 1.12 : 1))
        .chartXAxis {
            AxisMarks(values: labels.map { Double($0) }) { value in
                if let i = value.as(Double.self) {
                    AxisValueLabel(anchor: .top) { Text(dayLabel(history.bars[Int(i)], range: history.range)).foregroundStyle(DashboardStyle.secondary) }
                }
            }
        }
        .chartYAxis { axis(history.range == .week && !withWeight ? [] : history.stepTicks) { $0 == 0 ? "0" : "\(($0 / 1000).kilogramText)k" } }
        .chartOverlay { touch($0, count: history.bars.count) }
        .chartTextSize()
        .frame(height: 170)
        .animation(Motion.read(reduceMotion), value: selected)
        .reshapes("\(history.range.rawValue)|\(history.bars.last?.end ?? .distantPast)", reduce: reduceMotion)
        .accessibilityIdentifier("physique.stepsChart")
    }

    private func weightGraph(_ history: StepHistory) -> some View {
        let ticks = history.weightTicks
        let base = ticks.first ?? 0
        return Chart {
            if Appearance.shared.custom.chartStyle != .line {
                ForEach(history.bars, id: \.fromEnd) { bar in
                    if let kilograms = bar.kilograms {
                        AreaMark(x: .value("Day", Double(bar.id)), yStart: .value("Lowest, kg", base), yEnd: .value("kg", kilograms))
                            .foregroundStyle(DashboardStyle.glow(weightColour))
                            .accessibilityHidden(true)
                    }
                }
            }
            ForEach(history.bars, id: \.fromEnd) { bar in
                if let kilograms = bar.kilograms {
                    LineMark(x: .value("Day", Double(bar.id)), y: .value("kg", kilograms))
                        .foregroundStyle(weightColour)
                    PointMark(x: .value("Day", Double(bar.id)), y: .value("kg", kilograms))
                        .symbolSize(selected == bar.id ? 110 : history.range == .halfYear ? 22 : 45)
                        .foregroundStyle(weightColour)
                        .accessibilityLabel(describe(bar, weekly: history.range == .halfYear))
                }
            }
            line()
        }
        .chartXScale(domain: -0.5...(Double(history.bars.count) - 0.5))
        .chartYScale(domain: base...(ticks.last ?? 1))
        .chartXAxis(.hidden)
        .chartYAxis { axis(ticks) { $0.kilogramText } }
        .chartTextSize()
        .chartOverlay { touch($0, count: history.bars.count) }
        .frame(height: 120)
        .animation(Motion.read(reduceMotion), value: selected)
        .reshapes("\(history.range.rawValue)|\(history.bars.last?.end ?? .distantPast)", reduce: reduceMotion)
        .accessibilityIdentifier("physique.stepsWeightChart")
    }

    /// Marks the chosen day on both graphs.
    @ChartContentBuilder
    private func line() -> some ChartContent {
        if let selected, withWeight {
            RuleMark(x: .value("Selected", Double(selected)))
                .foregroundStyle(DashboardStyle.secondary).lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
        }
    }

    /// Labels take the same width on both graphs, so their days line up.
    private func axis(_ ticks: [Double], label: @escaping (Double) -> String) -> some AxisContent {
        AxisMarks(position: .leading, values: ticks) { value in
            AxisGridLine(stroke: StrokeStyle(dash: [4, 4])).foregroundStyle(DashboardStyle.border)
            if let number = value.as(Double.self) {
                AxisValueLabel {
                    Text(label(number)).foregroundStyle(DashboardStyle.secondary).fixedSize().frame(width: min(axisWidth, 90), alignment: .leading)
                }
            }
        }
    }

    private func dayLabel(_ bar: StepHistory.Bar, range: StepRange) -> String {
        switch range {
        case .week: bar.end.formatted(.australian.weekday(.abbreviated))
        case .month: bar.end.formatted(.australian.day().month(.abbreviated))
        case .halfYear: bar.start.formatted(.australian.month(.abbreviated))
        }
    }

    /// The chosen bar stands out. Otherwise today is paler, as it isn't over.
    private func shade(_ bar: StepHistory.Bar) -> Double {
        if let selected { return selected == bar.id ? 1 : 0.45 }
        return bar.isToday ? 0.5 : 1
    }

    private func touch(_ proxy: ChartProxy, count: Int) -> some View {
        GeometryReader { geometry in
            if let anchor = proxy.plotFrame {
                let frame = geometry[anchor]
                let select: (CGPoint) -> Void = { point in
                    guard count > 0, let x: Double = proxy.value(atX: min(max(0, point.x), frame.width)) else { return }
                    selected = min(max(Int(x.rounded()), 0), count - 1)
                }
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .frame(width: frame.width, height: frame.height)
                    .chartTouch(select)
                    .position(x: frame.midX, y: frame.midY)
                    .accessibilityHidden(true)
            }
        }
    }
}

/// Settings, Apple Health.
struct HealthSettingsView: View {
    @Environment(\.modelContext) private var context
    @AppStorage(HealthWeights.connectedKey) private var connected = false
    @AppStorage(HealthWeights.sendKey) private var sendWeighIns = HealthWeights.sendsByDefault
    @AppStorage(HealthWeights.stepsKey) private var showSteps = true
    @AppStorage(HealthWeights.lastWeightKey) private var lastWeight = 0.0
    @AppStorage(HealthWeights.lastDateKey) private var lastDate = 0.0
    @Environment(\.scenePhase) private var scenePhase
    @State private var missed = 0
    @State private var problem: String?
    @State private var confirming = false
    @State private var sent: String?
    @Query private var weighIns: [WeighIn]

    var body: some View {
        ThemedList {
            if !HealthLink.isAvailable {
                Text("Apple Health isn’t available on this device.")
            } else if connected {
                Section {
                    Toggle("Send weigh-ins", isOn: $sendWeighIns).accessibilityIdentifier("health.send")
                } footer: {
                    Note("A weigh-in goes to Health when you save it. If you edit or delete it later, Health changes too. Weigh-ins from before you connected aren’t sent by themselves, so none are doubled up.\(AppEdition.isBesideNextSet ? " Leave this off while Next Set is sending yours, or Health gets each one twice." : "")")
                }
                if sendWeighIns && missed > 0 {
                    Section {
                        Button(missed == 1 ? "Send 1 missed weigh-in" : "Send \(missed) missed weigh-ins", action: sendMissed)
                            .accessibilityIdentifier("health.sendMissed")
                    } footer: {
                        Note("Logged while sending was off. Send them only if they aren’t in Health already, or it gets them twice.")
                    }
                }
                if sendWeighIns && !weighIns.isEmpty {
                    Section {
                        Button(HealthLink.shared.sending ? "Sending…" : "Send all to Apple Health") { confirming = true }
                            .disabled(HealthLink.shared.sending)
                            .accessibilityIdentifier("health.sendAll")
                            .confirmationDialog(sendAllTitle, isPresented: $confirming, titleVisibility: .visible) {
                                Button("Send all", action: sendAll)
                            } message: {
                                Text("Any that Next Set already sent are replaced, not doubled. Any that got to Health another way, such as the old shortcut or another app, will be there twice.")
                            }
                    } footer: {
                        Note("Every weigh-in in Next Set, including those from before you connected and from backups.")
                    }
                }
                Section {
                    Toggle("Show steps", isOn: $showSteps).accessibilityIdentifier("health.steps")
                } footer: {
                    Note("Steps are only read, never changed. They aren’t saved in Next Set or in your backups.")
                }
                Section {
                    ValueRow("Last sent", value: lastSent)
                    if HealthLink.shared.weightRefused {
                        Label("Next Set isn’t allowed to save weight", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(DashboardStyle.caution)
                    }
                } footer: {
                    Note("To change what Next Set is allowed to use, open the Health app, tap your picture, then Apps, then \(AppEdition.name). Saving weight and reading it are allowed separately, so Full Access to read isn’t enough.")
                }
            } else {
                Section {
                    HealthConnectButton()
                } footer: {
                    Note("Next Set asks to save your weight and to read your steps. \(AppEdition.isBesideNextSet ? "Physique then shows your steps. Sending weigh-ins starts turned off, so Health doesn’t get each one twice." : "New weigh-ins then go to Health by themselves, and Physique shows your steps.")")
                }
            }
        }
        .navigationTitle("Apple Health")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: sendWeighIns) { Task { await HealthLink.shared.sendWaiting(in: context, asked: true) } }
        .task(id: scenePhase) {
            HealthLink.shared.checkPermission()
            countMissed()
        }
        .alert("Weigh-ins not sent", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK") {}
        } message: { Text(problem ?? "") }
        .alert("Weigh-ins sent", isPresented: Binding(get: { sent != nil }, set: { if !$0 { sent = nil } })) {
            Button("OK") {}
        } message: { Text(sent ?? "") }
    }

    private var sendAllTitle: String { weighIns.count == 1 ? "Send 1 weigh-in to Apple Health?" : "Send all \(weighIns.count) weigh-ins to Apple Health?" }

    private func sendAll() {
        let count: Int
        do { count = try HealthWeights.queueAll(in: context) } catch {
            problem = error.localizedDescription
            return
        }
        countMissed()
        Task {
            await HealthLink.shared.sendWaiting(in: context, asked: true)
            if let refused = HealthLink.shared.problem {
                problem = refused + " They’ll be sent once Health takes them."
            } else if (try? context.fetchCount(FetchDescriptor<HealthWeightChange>())) == 0 {
                sent = count == 1 ? "Your weigh-in is in Apple Health." : "All \(count) weigh-ins are in Apple Health."
            }
        }
    }

    private func countMissed() { missed = (try? HealthWeights.missed(in: context).count) ?? 0 }

    private func sendMissed() {
        do { try HealthWeights.queueMissed(in: context) } catch { problem = error.localizedDescription }
        countMissed()
        Task {
            await HealthLink.shared.sendWaiting(in: context, asked: true)
            // They stay in line, and go by themselves once Health takes them.
            if let refused = HealthLink.shared.problem { problem = refused }
        }
    }

    private var lastSent: String {
        guard lastWeight > 0 else { return "Nothing yet" }
        let day = Date(timeIntervalSinceReferenceDate: lastDate).formatted(.australian.day().month(.abbreviated))
        return "\(lastWeight.kilogramText) kg, \(day)"
    }
}
