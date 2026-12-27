import SwiftUI
import SwiftData

/// Reloads a review when workouts, the day or a setting it depends on changes.
private struct ReviewKey: Equatable {
    let span: ReviewSpan
    let date: Date?
    let revision: Int
    let day: Date
    let sunday: Bool
    let formula: OneRMFormula
    let lifts: [String]
    let sites: [String]
    let targets: Data
    let attempt: Int

    init(span: ReviewSpan, date: Date?, day: Date, targets: Data, attempt: Int = 0) {
        self.attempt = attempt
        let custom = Appearance.shared.custom
        self.span = span
        self.date = date
        self.day = day
        self.targets = targets
        revision = DataRevision.shared.value
        sunday = custom.weekStartsSunday
        formula = custom.formula
        lifts = custom.lifts.map(\.key) + custom.pinned
        sites = custom.measurementSites
    }
}

/// The last card on Home: the last finished week or month beside the one before it.
struct ProgressCard: View {
    let day: Date
    @Environment(\.modelContext) private var context
    @AppStorage("homeProgressSpan") private var span: ReviewSpan = .week
    @AppStorage(TrainingWeek.targetPreference) private var storedTargets = Data()
    @State private var review: ProgressReview?
    @State private var unreadable = false

    var body: some View {
        NavigationLink {
            ProgressReviewView(span: span)
        } label: {
            Panel(inset: 10) { DashboardRow(title: title, icon: "chart.line.uptrend.xyaxis", subtitle: subtitle) }
        }
        .buttonStyle(PressStyle())
        .accessibilityIdentifier("home.progress")
        .task(id: ReviewKey(span: span, date: nil, day: day, targets: storedTargets)) {
            do {
                review = try ProgressReview.load(span, containing: ProgressReview.latest(span, in: context), in: context,
                                                 targets: TrainingWeek.targets(storedTargets))
                unreadable = false
            } catch { unreadable = true }
        }
    }

    private var current: ProgressReview? { review.flatMap { $0.span == span ? $0 : nil } }

    private var title: String {
        if unreadable { return "Couldn’t read your progress" }
        guard let review = current else { return "Your progress" }
        let when = review.inProgress ? "This \(span.noun) so far" : span == .week ? "Last week" : ProgressReview.title(span, review.interval)
        let sessions = review.totals.sessions
        return "\(when): \(sessions) \(sessions == 1 ? "session" : "sessions"), \(review.totals.sets) sets"
    }

    private var subtitle: String { unreadable ? "Nothing was deleted. Open it to try again." : current?.finding ?? "Your weeks and months, side by side" }
}

/// The week or month in full, with arrows to step back through earlier ones.
struct ProgressReviewView: View {
    @Environment(\.modelContext) private var context
    @AppStorage(TrainingWeek.targetPreference) private var storedTargets = Data()
    @AppStorage(PhotoPrivacy.preference) private var lockPhotos = false
    /// Home shows the same span next time.
    @AppStorage("homeProgressSpan") private var chosenSpan: ReviewSpan = .week
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var span: ReviewSpan
    /// Nil opens the last finished week or month.
    @State private var date: Date?
    @State private var review: ProgressReview?
    @State private var unreadable = false
    @State private var attempt = 0
    @State private var hasPhotos = false
    @State private var showingPhotos = false
    @State private var showsAllLifts = false
    @State private var showsAllStalls = false
    private static let liftsShown = 5
    private static let stallsShown = 3

    init(span: ReviewSpan) {
        _span = State(initialValue: span)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DashboardStyle.space(14)) {
                Picker("Period", selection: $span) {
                    ForEach(ReviewSpan.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                if unreadable { ReadFailure(what: "your progress") { attempt += 1 } }
                if let review, !unreadable {
                    period(review)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(review.finding).font(.title2.weight(.bold)).accessibilityAddTraits(.isHeader)
                        if review.totals.sessions == 0 {
                            Text("Use the arrows to look at another \(review.span.noun).")
                                .font(.subheadline).foregroundStyle(DashboardStyle.secondary)
                        }
                    }
                    .padding(.horizontal, 4)
                    figures(review)
                    volume(review)
                    if review.span == .month { TrainedDays(review: review) }
                    if !review.lifts.isEmpty { lifts(review) }
                    worthALook(review)
                    if review.span == .week { muscles(review) } else { bodyPanel(review) }
                }
            }
            .padding(16)
        }
        .background(DashboardStyle.canvas)
        .navigationTitle("Progress")
        .navigationDestination(isPresented: $showingPhotos) { PhotoHistory(isUnlocked: true) }
        .animation(Motion.period(reduceMotion), value: review?.interval)
        .onChange(of: span) {
            chosenSpan = span
            date = nil
            showsAllLifts = false
            showsAllStalls = false
        }
        .task(id: ReviewKey(span: span, date: date, day: Calendar.current.startOfDay(for: .now), targets: storedTargets,
                            attempt: attempt)) {
            do {
                let shown = try date ?? ProgressReview.latest(span, in: context)
                review = try ProgressReview.load(span, containing: shown, in: context, targets: TrainingWeek.targets(storedTargets))
                hasPhotos = try context.fetchCount(FetchDescriptor<ProgressPhoto>()) > 0
                unreadable = false
            } catch { unreadable = true }
        }
        .sensoryFeedback(trigger: review?.interval) { old, _ in
            old != nil && Appearance.shared.custom.haptics ? .selection : nil
        }
    }

    // MARK: Period

    private func period(_ review: ProgressReview) -> some View {
        HStack {
            Button { step(review, by: -1) } label: {
                Image(systemName: "chevron.left").frame(width: 44, height: 44)
            }
            .disabled(!review.hasEarlier)
            .accessibilityLabel("Earlier \(review.span.noun)")
            Spacer()
            VStack(spacing: 2) {
                Text(ProgressReview.title(review.span, review.interval)).font(.headline)
                    .accessibilityIdentifier("progress.period")
                Text(comparison(review)).font(.footnote).foregroundStyle(DashboardStyle.secondary).multilineTextAlignment(.center)
            }
            Spacer()
            Button { step(review, by: 1) } label: {
                Image(systemName: "chevron.right").frame(width: 44, height: 44)
            }
            .disabled(review.inProgress)
            .accessibilityLabel("Later \(review.span.noun)")
        }
    }

    private func step(_ review: ProgressReview, by amount: Int) {
        date = TrainingWeek.calendar.date(byAdding: review.span.component, value: amount, to: review.interval.start)
    }

    private func comparison(_ review: ProgressReview) -> String {
        if review.inProgress { return "So far, compared with the same days last \(review.span.noun)" }
        let before = ProgressReview.title(review.span, review.previousInterval)
        return review.previous.sessions == 0 ? "No workouts to compare with in \(before)" : "Compared with \(before)"
    }

    // MARK: Totals

    private func figures(_ review: ProgressReview) -> some View {
        Panel {
            VStack(alignment: .leading, spacing: 16) {
                AdaptiveRow {
                    ReviewFigure(label: "Sessions",
                                 value: review.span == .week ? "\(review.totals.sessions) of \(review.weeklyGoal)"
                                                             : "\(review.totals.sessions)",
                                 number: Double(review.totals.sessions),
                                 change: review.sessionChange(short: false), good: review.sessionsUp)
                    ReviewFigure(label: "Working sets", value: "\(review.totals.sets)", number: Double(review.totals.sets),
                                 change: review.setChange(short: false), good: review.totals.sets > review.previous.sets)
                }
                AdaptiveRow {
                    ReviewFigure(label: "Volume", value: ProgressReview.mass(review.totals.volume), number: review.totals.volume,
                                 change: review.volumeChange(short: false),
                                 good: review.totals.volume > review.previous.volume)
                    ReviewFigure(label: "Average body weight",
                                 value: review.averageWeight.map { "\(Self.decimal($0)) kg" } ?? "No weigh-ins",
                                 number: review.averageWeight ?? 0,
                                 change: weightChange(review), good: false)
                }
            }
        }
    }

    private func weightChange(_ review: ProgressReview) -> String? {
        guard let now = review.averageWeight, let before = review.previousWeight else { return nil }
        let change = now - before
        guard abs(change) >= 0.05 else { return "Same" }
        return "\(Self.decimal(abs(change))) kg \(change > 0 ? "more" : "less")"
    }

    static func decimal(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(1))) }

    /// A heading on the page, over the card it names.
    private func headed<Heading: View, Content: View>(@ViewBuilder heading: () -> Heading,
                                                      @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            heading().padding(.horizontal, 4).padding(.top, 4)
            Panel { content() }
        }
    }

    private func volume(_ review: ProgressReview) -> some View {
        headed {
            SectionHeading(title: review.span == .week ? "Volume by day" : "Volume by month",
                           detail: VolumeBars.usesTonnes(review) ? "tonnes" : "kg")
        } content: {
            VolumeBars(review: review, height: 100).reshapes("\(review.interval)", reduce: reduceMotion)
        }
    }

    // MARK: Lifts

    private func lifts(_ review: ProgressReview) -> some View {
        let shown = showsAllLifts ? review.lifts : Array(review.lifts.prefix(Self.liftsShown))
        return headed {
            SectionHeading(title: "Main lifts", detail: "estimated 1RM")
        } content: {
            ForEach(shown) { lift in
                NavigationLink {
                    LiftHistory(name: lift.name, exerciseKey: lift.key)
                } label: {
                    ChangeRow(title: lift.name, detail: lift.bestSet, value: "\(Self.decimal(lift.estimate)) kg",
                              change: liftChange(lift), good: lift.wentUp)
                }
                .buttonStyle(PressStyle())
            }
            if review.lifts.count > Self.liftsShown {
                Button(showsAllLifts ? "Show fewer" : "Show all \(review.lifts.count) lifts") {
                    withAnimation(Motion.period(reduceMotion)) { showsAllLifts.toggle() }
                }
                    .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
            }
            if review.inProgress {
                Text("Lifts and body weight are compared with all of last \(review.span.noun).")
                    .font(.footnote).foregroundStyle(DashboardStyle.secondary)
            }
        }
    }

    private func liftChange(_ lift: ProgressReview.Lift) -> String {
        guard let change = lift.change else { return "–" }
        guard abs(change) >= ProgressReview.tolerance else { return "Same" }
        return change.formatted(.number.precision(.fractionLength(1)).sign(strategy: .always())).withMinusSigns
    }

    // MARK: Worth a look

    @ViewBuilder
    private func worthALook(_ review: ProgressReview) -> some View {
        let under = review.inProgress || review.totals.sessions == 0 ? [] : review.muscles.filter { $0.short > 0 }
        let stalls = showsAllStalls ? review.stalls : Array(review.stalls.prefix(Self.stallsShown))
        if !stalls.isEmpty || !under.isEmpty {
            DashboardHeading(title: "Worth a look").padding(.horizontal, 4).padding(.top, 4)
            ForEach(stalls) { stall in
                NavigationLink {
                    LiftHistory(name: stall.name, exerciseKey: stall.key)
                } label: {
                    CautionRow(title: "\(stall.name) \(stall.matched ? "has stayed at" : "hasn’t passed") \(stall.bestSet)",
                               detail: "\(stall.weeks) weeks and \(stall.sessions) sessions without an increase. Open its history.")
                }
                .buttonStyle(PressStyle())
            }
            if review.stalls.count > Self.stallsShown {
                Button(showsAllStalls ? "Show fewer" : "Show all \(review.stalls.count) lifts") {
                    withAnimation(Motion.period(reduceMotion)) { showsAllStalls.toggle() }
                }
                    .font(.subheadline.weight(.semibold)).frame(minHeight: 44).padding(.horizontal, 4)
            }
            if !under.isEmpty {
                NavigationLink {
                    MuscleSummary(date: review.interval.start)
                } label: {
                    CautionRow(title: underTitle(under), detail: underDetail(under))
                }
                .buttonStyle(PressStyle())
            }
        }
    }

    private func underTitle(_ muscles: [ProgressReview.Muscle]) -> String {
        guard muscles.count == 1, let muscle = muscles.first else { return "\(muscles.count) muscle groups were under target" }
        return "\(muscle.name): \(muscle.short) \(muscle.short == 1 ? "set" : "sets") under target"
    }

    private func underDetail(_ muscles: [ProgressReview.Muscle]) -> String {
        if muscles.count == 1, let muscle = muscles.first {
            return "\(muscle.done) of \(muscle.target) sets. Open muscle-group sets."
        }
        return muscles.map { "\($0.name) \($0.done) of \($0.target)" }.joined(separator: ", ") + "."
    }

    // MARK: Muscles and body

    private func muscles(_ review: ProgressReview) -> some View {
        headed {
            SectionHeading(title: "Muscle-group sets", detail: review.muscles.isEmpty ? "" : "done of target")
        } content: {
            if review.muscles.isEmpty {
                Text("Set weekly targets to see how close you were for each muscle group.")
                    .font(.subheadline).foregroundStyle(DashboardStyle.secondary)
            }
            ForEach(review.muscles) { muscle in
                MuscleBar(muscle: muscle)
            }
            NavigationLink {
                MuscleSummary(date: review.interval.start)
            } label: {
                DashboardRow(title: review.muscles.isEmpty ? "Set weekly targets" : "All muscle groups", icon: "figure.arms.open")
            }
            .buttonStyle(PressStyle())
        }
    }

    @ViewBuilder
    private func bodyPanel(_ review: ProgressReview) -> some View {
        let weights = review.averageWeight.flatMap { now in review.previousWeight.map { (from: $0, to: now) } }
        if weights != nil || !review.body.isEmpty || hasPhotos {
            headed {
                SectionHeading(title: "Body", detail: "change over the month")
            } content: {
                if let weights {
                    ChangeRow(title: "Body weight",
                              detail: "\(Self.decimal(weights.from)) to \(Self.decimal(weights.to)) kg average",
                              change: Self.signed(weights.to - weights.from, "kg"))
                }
                ForEach(review.body) { row in
                    let unit = MeasurementSite.unit(row.site)
                    ChangeRow(title: row.site, detail: "\(Self.decimal(row.from)) to \(Self.decimal(row.to)) \(unit)",
                              change: Self.signed(row.to - row.from, unit))
                }
                if hasPhotos {
                    Button { Task { await openPhotos() } } label: {
                        DashboardRow(title: "Compare progress photos", icon: "rectangle.split.2x1")
                    }
                    .buttonStyle(PressStyle())
                }
            }
        }
    }

    private static func signed(_ change: Double, _ unit: String) -> String {
        abs(change) < 0.05 ? "Same"
            : change.formatted(.number.precision(.fractionLength(1)).sign(strategy: .always())).withMinusSigns + " " + unit
    }

    private func openPhotos() async {
        if lockPhotos {
            guard await PhotoPrivacy.authenticate(reason: "Compare your progress photos.") else { return }
        }
        showingPhotos = true
    }
}

// MARK: Wording for the figures

extension ProgressReview {
    var weeklyGoal: Int { max(1, Appearance.shared.custom.weeklyGoal) }

    var sessionsUp: Bool {
        span == .week ? totals.sessions >= weeklyGoal : totals.sessions > previous.sessions
    }

    /// A week is held against the goal, a month against the month before.
    func sessionChange(short: Bool) -> String? {
        guard span == .week else { return Self.difference(totals.sessions, previous.sessions, short: short, if: compares) }
        let left = weeklyGoal - totals.sessions
        if left <= 0 { return "Goal met" }
        return inProgress ? "\(left) to go" : "\(left) under goal"
    }

    func setChange(short: Bool) -> String? {
        Self.difference(totals.sets, previous.sets, short: short, if: compares)
    }

    func volumeChange(short: Bool) -> String? {
        guard compares, let percent = Self.percent(totals.volume, from: previous.volume) else { return nil }
        if percent == 0 { return "Same" }
        return short ? (percent > 0 ? "+" : "−") + "\(abs(percent))%" : "\(abs(percent))% \(percent > 0 ? "more" : "less")"
    }

    private var compares: Bool { previous.sessions > 0 }

    private static func difference(_ value: Int, _ old: Int, short: Bool, if compares: Bool) -> String? {
        guard compares else { return nil }
        let change = value - old
        if change == 0 { return "Same" }
        return short ? (change > 0 ? "+" : "−") + "\(abs(change))" : "\(abs(change)) \(change > 0 ? "more" : "fewer")"
    }
}

// MARK: Pieces

private struct SectionHeading: View {
    let title: String
    let detail: String

    var body: some View {
        HeadingRow(title: title, alignment: .firstTextBaseline) {
            Text(detail).font(.footnote).foregroundStyle(DashboardStyle.secondary)
        }
    }
}

private struct ReviewFigure: View {
    let label: String
    let value: String
    /// The number in `value`, so its digits can roll from one week to another.
    let number: Double
    let change: String?
    let good: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value).font(.title2.weight(.bold)).numeric().rolls(number)
            Text(label).font(.footnote).foregroundStyle(DashboardStyle.secondary)
            if let change {
                HStack(spacing: 4) {
                    if good {
                        Image(systemName: change == "Goal met" ? "checkmark" : "arrow.up").accessibilityHidden(true)
                    }
                    Text(change)
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(good ? DashboardStyle.highlightColour : DashboardStyle.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// Volume for each day of the week, or for six months with the chosen one highlighted.
private struct VolumeBars: View {
    let review: ProgressReview
    let height: CGFloat

    @Environment(\.dynamicTypeSize) private var textSize

    static func usesTonnes(_ review: ProgressReview) -> Bool { (review.bars.map(\.volume).max() ?? 0) >= 1000 }

    var body: some View {
        let top = max(review.bars.map(\.volume).max() ?? 0, 1)
        let tonnes = Self.usesTonnes(review)
        Group {
            if textSize >= .xxLarge { lines(top: top, tonnes: tonnes) } else { columns(top: top, tonnes: tonnes) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Volume")
        .accessibilityValue(review.bars.map { "\(spoken($0.start)) \(ProgressReview.mass($0.volume))" }.joined(separator: ", "))
    }

    private func isBright(_ bar: ProgressReview.Bar) -> Bool {
        review.span == .week ? bar.volume > 0 : bar.id == review.bars.last?.id
    }

    private func columns(top: Double, tonnes: Bool) -> some View {
        HStack(alignment: .bottom, spacing: 8) {
            ForEach(review.bars) { bar in
                let bright = isBright(bar)
                VStack(spacing: 5) {
                    Text(value(bar.volume, tonnes: tonnes)).font(.caption.weight(.semibold)).numeric().rolls(bar.volume)
                        .foregroundStyle(bright ? Color.primary : DashboardStyle.secondary)
                    UnevenRoundedRectangle(topLeadingRadius: 6, bottomLeadingRadius: 2, bottomTrailingRadius: 2, topTrailingRadius: 6)
                        .fill(bright ? DashboardStyle.highlightColour : DashboardStyle.border)
                        .frame(maxWidth: 34)
                        .frame(height: max(3, height * CGFloat(bar.volume / top)))
                    Text(label(bar.start)).font(.caption).foregroundStyle(DashboardStyle.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
            }
        }
    }

    /// Bars on their side, so bigger words and numbers have room.
    private func lines(top: Double, tonnes: Bool) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 10) {
            ForEach(review.bars) { bar in
                GridRow {
                    Text(label(bar.start)).foregroundStyle(DashboardStyle.secondary).fixedSize()
                    GeometryReader { space in
                        Capsule().fill(isBright(bar) ? DashboardStyle.highlightColour : DashboardStyle.border)
                            .frame(width: max(4, space.size.width * CGFloat(bar.volume / top)), height: 14)
                            .frame(maxHeight: .infinity)
                    }
                    Text(value(bar.volume, tonnes: tonnes)).fontWeight(.semibold).numeric().rolls(bar.volume).fixedSize()
                        .gridColumnAlignment(.trailing)
                }
            }
        }
        .font(.subheadline)
    }

    private func value(_ volume: Double, tonnes: Bool) -> String {
        if volume <= 0 { return "–" }
        return tonnes ? (volume / 1000).formatted(.number.precision(.fractionLength(1))) : "\(Int(volume.rounded()))"
    }

    private func label(_ date: Date) -> String {
        if review.span == .week { return date.formatted(.australian.weekday(.abbreviated)) }
        return date.formatted(.australian.month(.abbreviated))
    }

    private func spoken(_ date: Date) -> String {
        if review.span == .week { return date.formatted(.australian.weekday(.wide)) }
        return date.formatted(.australian.month(.wide))
    }
}

private struct TrainedDays: View {
    let review: ProgressReview

    var body: some View {
        let calendar = TrainingWeek.calendar
        let count = calendar.range(of: .day, in: .month, for: review.interval.start)?.count ?? 30
        let leading = (calendar.component(.weekday, from: review.interval.start) - calendar.firstWeekday + 7) % 7
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 7)
        VStack(alignment: .leading, spacing: 8) {
            SectionHeading(title: "Days trained", detail: "\(review.trainedDays.count) of \(count)")
                .padding(.horizontal, 4).padding(.top, 4)
            Panel { LazyVGrid(columns: columns, spacing: 6) {
                ForEach(0..<7, id: \.self) { index in
                    Text(symbols[(calendar.firstWeekday - 1 + index) % 7]).font(.caption).foregroundStyle(DashboardStyle.secondary)
                }
                ForEach(0..<leading, id: \.self) { index in
                    Color.clear.frame(height: 34).id("blank\(index)")
                }
                ForEach(1...count, id: \.self) { number in
                    let day = calendar.date(byAdding: .day, value: number - 1, to: review.interval.start) ?? review.interval.start
                    let trained = review.trainedDays.contains(day)
                    Text("\(number)").font(.footnote.weight(.semibold)).numeric()
                        .frame(maxWidth: .infinity, minHeight: 34)
                        .foregroundStyle(trained ? DashboardStyle.highlightInk : DashboardStyle.secondary)
                        .background(trained ? DashboardStyle.highlightColour : DashboardStyle.field,
                                    in: RoundedRectangle(cornerRadius: DashboardStyle.radius(10)))
                        .id("day\(number)")
                }
            }
            // Seven columns only have so much room. The same days are read out below.
            .dynamicTypeSize(...DynamicTypeSize.accessibility2) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Days trained")
            .accessibilityValue(review.trainedDays.isEmpty ? "None"
                : review.trainedDays.sorted().map { "\(calendar.component(.day, from: $0))" }.joined(separator: ", "))
        }
    }
}

private struct ChangeRow: View {
    let title: String
    let detail: String
    var value = ""
    let change: String
    var good = false

    var body: some View {
        AdaptiveRow(spacing: 10, alignment: .center) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail).font(.footnote).foregroundStyle(DashboardStyle.secondary).numeric()
            }
            .multilineTextAlignment(.leading)
            FillingSpace()
            HStack(spacing: 10) {
                if !value.isEmpty { Text(value).font(.callout.weight(.bold)).numeric().fixedSize() }
                Text(change).font(.subheadline.weight(.semibold)).numeric().fixedSize()
                    .foregroundStyle(good ? DashboardStyle.highlightColour : DashboardStyle.secondary)
                    .frame(minWidth: 52, alignment: .trailing)
            }
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

private struct CautionRow: View {
    let title: String
    let detail: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle").foregroundStyle(DashboardStyle.caution).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail).font(.footnote).foregroundStyle(DashboardStyle.secondary)
            }
            Spacer(minLength: 4)
            Chevron()
        }
        .multilineTextAlignment(.leading)
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .modifier(CautionPanel(radius: 14))
        .accessibilityElement(children: .combine)
    }
}

/// The amber background for things that need attention.
struct CautionPanel: ViewModifier {
    var radius: CGFloat = 18

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: DashboardStyle.radius(radius))
        content
            .background(DashboardStyle.caution.opacity(0.14), in: shape)
            .background(DashboardStyle.surface, in: shape)
            .overlay { shape.strokeBorder(DashboardStyle.caution.opacity(0.4)).allowsHitTesting(false) }
            .contentShape(shape)
    }
}

/// How much of something is done, as a bar that grows and shrinks when it changes.
struct ShareBar: View {
    let share: Double
    let colour: Color
    var height: CGFloat = 9

    var body: some View {
        GeometryReader { space in
            Capsule().fill(DashboardStyle.field)
            Capsule().fill(colour).frame(width: space.size.width * CGFloat(min(1, max(0, share))))
        }
        .frame(height: height)
    }
}

private struct MuscleBar: View {
    let muscle: ProgressReview.Muscle
    @Environment(\.appAccent) private var accent

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(muscle.name)
                Spacer(minLength: 0)
                Text("\(muscle.done) of \(muscle.target)").fontWeight(.semibold).numeric().rolls(Double(muscle.done))
            }
            .font(.subheadline)
            ShareBar(share: Double(muscle.done) / Double(max(1, muscle.target)),
                     colour: muscle.short == 0 ? DashboardStyle.highlightColour : accent.accent)
        }
        .frame(minHeight: 28)
        .accessibilityElement(children: .combine)
    }
}
