import SwiftUI
import SwiftData

enum SecretMode {
    static let preference = "nextSetSecretMode"
}

/// Picks the day to suggest on Home when days follow the saved order. `WeekSchedule` does it by weekday.
enum UpNext {
    static let skipKey = "homeUpNextSkip"

    struct Mark: Equatable {
        let planID: UUID
        let date: Date
    }

    /// The day after the most recent logged or skipped day, wrapping round. With neither,
    /// or when that day has been deleted, the first day.
    static func next(_ order: [UUID], lastLogged: Mark?, skipped: Mark?) -> UUID? {
        guard let first = order.first else { return nil }
        var reference = lastLogged
        if let skipped, skipped.date >= (lastLogged?.date ?? .distantPast) { reference = skipped }
        guard let reference, let index = order.firstIndex(of: reference.planID) else { return first }
        return order[(index + 1) % order.count]
    }

    static func encode(_ mark: Mark) -> String {
        mark.planID.uuidString + "|" + String(mark.date.timeIntervalSince1970)
    }

    static func decode(_ raw: String) -> Mark? {
        let parts = raw.split(separator: "|")
        guard parts.count == 2, let id = UUID(uuidString: String(parts[0])),
              let seconds = Double(parts[1]) else { return nil }
        return Mark(planID: id, date: Date(timeIntervalSince1970: seconds))
    }
}

/// The recent history Home needs, read once per change instead of on every redraw.
struct HomeSummary {
    struct Weight {
        let kilograms: Double
        let date: Date
        let perWeek: Double?
    }

    struct Record {
        let name: String
        let kilograms: Double
        let date: Date
    }

    var lastByPlan: [UUID: Date] = [:]
    var topSetByPlan: [UUID: String] = [:]
    var lastLogged: UpNext.Mark?
    var trainedDays: Set<Date> = []
    var weekSessions = 0
    var weekSets = 0
    var weekVolume = 0.0
    var streakWeeks = 0
    var weight: Weight?
    var record: Record?
    var hasWorkouts = false

    static func load(planIDs: Set<UUID>, in context: ModelContext, now: Date = .now) throws -> HomeSummary {
        var result = HomeSummary()
        for id in planIDs {
            guard let last = try DayLog.latest(id, in: context) else { continue }
            result.lastByPlan[id] = last.startedAt
            result.topSetByPlan[id] = last.topSet
            if last.startedAt > (result.lastLogged?.date ?? .distantPast) {
                result.lastLogged = UpNext.Mark(planID: id, date: last.startedAt)
            }
        }
        let calendar = TrainingWeek.calendar
        if let week = calendar.dateInterval(of: .weekOfYear, for: now) {
            let start = week.start, end = week.end
            let sessions = try context.fetch(FetchDescriptor<IndexedSession>(
                predicate: #Predicate { $0.startedAt >= start && $0.startedAt < end }))
            result.weekSessions = sessions.count
            result.trainedDays = Set(sessions.map { calendar.startOfDay(for: $0.startedAt) })
            result.weekSets = try context.fetchCount(FetchDescriptor<IndexedWorkoutSet>(
                predicate: #Predicate { $0.counted == true && $0.startedAt >= start && $0.startedAt < end }))
            // Assistance takes weight off a lift, so it isn't weight moved.
            result.weekVolume = try SummaryTable.rows(in: week, context: context)
                .filter { $0.metric != .assisted }
                .reduce(0) { $0 + $1.volume }
            result.streakWeeks = try streak(from: week.start, calendar: calendar, in: context)
        }
        result.hasWorkouts = try context.fetchCount(FetchDescriptor<IndexedSession>()) > 0
        var weights = FetchDescriptor<WeighIn>(sortBy: [SortDescriptor(\WeighIn.recordedAt, order: .reverse)])
        weights.fetchLimit = 60
        let readings = try context.fetch(weights)
        if let latest = readings.first {
            let trend = WeightTrend(samples: readings.map { ($0.recordedAt, $0.kilograms) }, days: 14, now: now)
            result.weight = Weight(kilograms: latest.kilograms, date: latest.recordedAt, perWeek: trend?.kilogramsPerWeek)
        }
        var maxes = FetchDescriptor<OneRepMax>(sortBy: [SortDescriptor(\OneRepMax.date, order: .reverse)])
        maxes.fetchLimit = 1
        if let latest = try context.fetch(maxes).first {
            result.record = Record(name: latest.exerciseName, kilograms: latest.kilograms, date: latest.date)
        }
        return result
    }

    /// The heaviest completed set of the day's first loaded exercise, e.g. "Bench Press 100 kg × 6".
    /// For an assisted exercise it's the set with the least help. More reps settles a tie.
    static func topSet(_ movements: [WorkoutExercise]) -> String? {
        for movement in movements where movement.mode.usesLoad {
            let assisted = movement.mode == .assisted
            let sets = movement.sets.filter { $0.completedAt != nil && $0.canComplete && $0.kind != .warmUp }
            let best = sets.max { a, b in
                let left = a.kilograms ?? 0
                let right = b.kilograms ?? 0
                if left == right { return (Int(a.reps) ?? 0) < (Int(b.reps) ?? 0) }
                return assisted ? left > right : left < right
            }
            if let best, let kg = best.kilograms {
                let help = assisted ? " assisted" : ""
                return "\(movement.name) \(kg.kilogramText) kg\(help) × \(best.reps)"
            }
        }
        return nil
    }

    /// Weeks in a row with at least one workout, counting back from this week (or last week
    /// if nothing is logged yet this week).
    static func streak(from thisWeek: Date, calendar: Calendar, in context: ModelContext) throws -> Int {
        var weeks = Set<Date>()
        var readFrom = Date.distantFuture
        // Reads about a year at a time, so a long streak is counted in full.
        func trained(_ week: Date) throws -> Bool {
            if week < readFrom {
                let until = readFrom
                let since = calendar.date(byAdding: .day, value: -400, to: week) ?? .distantPast
                var descriptor = FetchDescriptor<IndexedSession>(
                    predicate: #Predicate { $0.startedAt >= since && $0.startedAt < until })
                descriptor.propertiesToFetch = [\.startedAt]
                for session in try context.fetch(descriptor) {
                    if let start = calendar.dateInterval(of: .weekOfYear, for: session.startedAt)?.start { weeks.insert(start) }
                }
                readFrom = since
            }
            return weeks.contains(week)
        }
        var cursor = thisWeek
        if try !trained(cursor), let previous = calendar.date(byAdding: .weekOfYear, value: -1, to: cursor) { cursor = previous }
        var count = 0
        while try trained(cursor), let previous = calendar.date(byAdding: .weekOfYear, value: -1, to: cursor) {
            count += 1
            cursor = previous
        }
        return count
    }
}

/// The next day's exercises as Home lists them, with the weight each opens at.
struct UpNextLine: Identifiable, Equatable {
    let id: UUID
    let name: String
    let prescription: String
    let weight: String?

    /// Read the way the logging screen reads the day, so both show the same weight.
    static func load(_ plan: TrainingPlan, in context: ModelContext) throws -> [UpNextLine] {
        try DaySheet.load(plan, in: context).cards.filter { !$0.ended }.map { card in
            let row = card.rows.first { !$0.saved } ?? card.rows.first
            let count = card.planned > 0 ? card.planned : card.rows.count
            let reps = card.movement.lowerReps.flatMap { low in card.movement.upperReps.map { low == $0 ? "\(low)" : "\(low)–\($0)" } }
            let unit = card.movement.mode == .timed ? " s" : ""
            return UpNextLine(id: card.id, name: card.movement.name,
                              prescription: reps.map { "\(count) × \($0)\(unit)" } ?? "\(count) \(count == 1 ? "set" : "sets")",
                              weight: row?.set.kilograms.map { "\($0.kilogramText) kg" })
        }
    }
}

/// What the week's cards on Home show.
struct TrainedWeek: Equatable {
    var sessions = 0
    var goal = 1
    var days: Set<Date> = []

    /// How much of the goal is done, from 0 to 1.
    var share: Double { min(1, Double(sessions) / Double(max(1, goal))) }

    /// A workout has just met the goal. Lowering the goal in Settings doesn't count.
    func meetsGoal(after old: TrainedWeek) -> Bool {
        goal == old.goal && sessions >= goal && old.sessions < old.goal
    }
}

struct HomeView: View {
    var body: some View { Rereadable { HomeTab() } }
}

private struct HomeTab: View {
    @Environment(\.modelContext) private var context
    @Environment(\.appAccent) private var accent
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.readAgain) private var readAgain
    @Query(sort: \TrainingPlan.title) private var plans: [TrainingPlan]
    @AppStorage(ProgrammeDayOrder.preferenceKey) private var dayOrder = ""
    @AppStorage(DayTileSize.preference) private var tileSize: DayTileSize = .standard
    @AppStorage(UpNext.skipKey) private var skipRaw = ""
    @AppStorage(WeekSchedule.skipKey) private var weekSkip = 0.0
    @State private var summary = HomeSummary()
    /// The first exercises of the suggested day and the one Skip would bring, so Skip can move them all together.
    @State private var lines: [UUID: [UpNextLine]] = [:]
    /// Which way Up next last moved: on with Skip, or back with Undo.
    @State private var movedOn = true
    /// The week as it's drawn. It waits for Home to be on screen, so a finished workout can be seen to count.
    @State private var week = TrainedWeek()
    @State private var weekShown = false
    /// How much of the goal ring is filled.
    @State private var ring = 0.0
    @State private var onScreen = false
    /// The numbers have been read, so "Not done yet" is known to be true.
    @State private var loaded = false
    @State private var unreadable = false
    /// Reloads the date, week and goal when a new day starts while the app is open or put away.
    @State private var today = Calendar.current.startOfDay(for: .now)
    @State private var openedDay: TrainingPlan?
    @State private var creating = false
    @State private var reordering = false
    /// The day just skipped, and the setting that brings it back.
    @State private var skipped: Skip?

    private struct Skip: Equatable {
        let title: String
        let before: String
        let weekBefore: Double
    }

    /// The suggested day and where it sits among the others.
    private struct Suggestion {
        let plan: TrainingPlan
        /// A name for each part of the bar: the days in order, or the training days of the week.
        let names: [String]
        let index: Int
        /// "Day 1 of 3", or "Tomorrow" when days are chosen by weekday.
        let place: String
        let canSkip: Bool
        /// Only when days are chosen by weekday.
        var slot: WeekSchedule.Slot?
        var upcoming: [WeekSchedule.Slot] = []
    }

    private struct ReloadKey: Equatable {
        let revision: Int
        let plans: [UUID]
        let weekStart: Bool
        let day: Date
    }

    private struct WeekKey: Equatable {
        let week: TrainedWeek
        let ready: Bool
    }

    private struct LinesKey: Equatable {
        let plan: UUID?
        let changedAt: Data?
        let revision: Int
        let day: Date
    }

    private var custom: CustomSettings { Appearance.shared.custom }

    private var tileHeight: CGFloat {
        switch tileSize {
        case .small: 60
        case .standard: 76
        case .large: 104
        }
    }

    /// Cards in order. The three about this week share one card when they are next to each other.
    private var rows: [[HomeCard]] {
        let week: Set<HomeCard> = [.weeklyGoal, .thisWeek, .quickStats]
        var result: [[HomeCard]] = []
        for card in custom.enabledCards {
            if let last = result.last?.last, week.contains(last), week.contains(card) {
                result[result.count - 1].append(card)
            } else {
                result.append([card])
            }
        }
        return result
    }

    var body: some View {
        let ordered = ProgrammeDayOrder.ordered(plans, preference: dayOrder)
        let next = suggestion(ordered)
        let nextID = next?.plan.id
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: DashboardStyle.space(14)) {
                    if unreadable || _plans.fetchError != nil {
                        ReadFailure(what: "your training", retry: readAgain)
                        // The days can still be opened, without numbers that might be wrong.
                        if !ordered.isEmpty { allDays(ordered, nextID: nil) }
                    } else if ordered.isEmpty {
                        emptyState
                    } else {
                        ForEach(rows, id: \.self) { row in card(row, ordered: ordered, next: next) }
                    }
                    if summary.hasWorkouts { BackupWarningCard() }
                }
                .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 16)
            }
            .background(DashboardStyle.canvas)
            .navigationTitle(AppEdition.name)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink {
                        SettingsView()
                    } label: {
                        Label("Settings", systemImage: "gearshape")
                    }
                    .accessibilityIdentifier("home.settings")
                }
            }
            .safeAreaInset(edge: .bottom) {
                if let skipped {
                    ActionBar(text: "Skipped \(skipped.title)", action: "Undo", identifier: "home.undoSkip",
                              dismiss: { self.skipped = nil }) { undoSkip(skipped) }
                }
            }
            .navigationDestination(item: $openedDay) { ProgrammeDayView(plan: $0) }
            .sheet(isPresented: $creating) { PlanEditor(plan: nil) }
            .sheet(isPresented: $reordering) { DayOrderEditor(plans: ordered) }
            .task(id: ReloadKey(revision: DataRevision.shared.value, plans: plans.map(\.id),
                                weekStart: custom.weekStartsSunday, day: today)) {
                do {
                    summary = try HomeSummary.load(planIDs: Set(plans.map(\.id)), in: context)
                    loaded = true
                    unreadable = false
                    if !weekShown {
                        week = trainedWeek
                        weekShown = true
                    }
                } catch { unreadable = true }
            }
            .task(id: LinesKey(plan: nextID, changedAt: next?.plan.movements, revision: DataRevision.shared.value, day: today)) {
                guard let next else { return }
                lines[next.plan.id] = (try? UpNextLine.load(next.plan, in: context)) ?? []
                if let after = following(next, ordered) { lines[after.id] = (try? UpNextLine.load(after, in: context)) ?? [] }
            }
            .task(id: WeekKey(week: trainedWeek, ready: loaded && onScreen)) { await showWeek() }
            .onAppear { onScreen = true }
            .onDisappear { onScreen = false }
            // The bar stays until something else changes: a set is saved, or the days are edited.
            .onChange(of: DataRevision.shared.value) { withAnimation(Motion.bar(reduceMotion)) { skipped = nil } }
            .onChange(of: ordered.map(\.id)) { withAnimation(Motion.bar(reduceMotion)) { skipped = nil } }
        }
        .onChange(of: scenePhase) { checkDay() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            checkDay()
        }
    }

    private var trainedWeek: TrainedWeek {
        TrainedWeek(sessions: summary.weekSessions, goal: max(1, custom.weeklyGoal), days: summary.trainedDays)
    }

    /// Fills the ring and ticks today off. When Home first opens, only the ring moves.
    private func showWeek() async {
        guard loaded, onScreen else { return }
        let now = trainedWeek
        // Coming back from another page, that page is still sliding away.
        do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
        withAnimation(Motion.ring(reduceMotion)) { ring = now.share }
        guard now != week else { return }
        if now.meetsGoal(after: week) { Haptic.finish() }
        withAnimation(Motion.period(reduceMotion)) { week = now }
    }

    private func checkDay() {
        let day = Calendar.current.startOfDay(for: .now)
        if day != today { today = day }
    }

    @ViewBuilder
    private func card(_ row: [HomeCard], ordered: [TrainingPlan], next: Suggestion?) -> some View {
        switch row[0] {
        case .upNext:
            if let next { upNextCard(next) }
        case .weeklyGoal, .quickStats, .thisWeek: weekCard(row)
        case .bodyWeight: weightCard
        case .latestRecord: recordCard
        case .allDays: allDays(ordered, nextID: next?.plan.id)
        case .progress: ProgressCard(day: today)
        }
    }

    private var emptyState: some View {
        EmptyScreen(icon: "dumbbell", title: "Add your first training day",
                    detail: "Name it, such as Push or Legs, and choose its exercises. Home then suggests your days in order, on whatever day you train.") {
            Button("Add a day") { creating = true }.buttonStyle(DashboardAction())
            NavigationLink("Restore a backup") { BackupView() }
                .buttonStyle(DashboardAction(primary: false))
                .accessibilityIdentifier("home.restore")
            if AppEdition.isBesideNextSet {
                Text("This is a separate app, so it starts empty. To bring your training over, open Next Set, export a backup from Settings, Backup, then restore that file here. Next Set keeps its own copy.")
                    .font(.footnote).foregroundStyle(DashboardStyle.secondary).padding(.top, 6)
            }
        }
    }

    // MARK: Up next

    /// The day for today from the weekly schedule if there is one, otherwise the next one in order.
    private func suggestion(_ ordered: [TrainingPlan]) -> Suggestion? {
        let calendar = TrainingWeek.calendar
        let ids = Set(ordered.map(\.id))
        let skipped = weekSkip > 0 ? Date(timeIntervalSince1970: weekSkip) : nil
        let upcoming = custom.week.upcoming(ids, logged: summary.lastByPlan, skipped: skipped, now: today, calendar: calendar)
        if let slot = WeekSchedule.next(upcoming, skipped: skipped), let plan = ordered.first(where: { $0.id == slot.planID }) {
            let days = custom.week.weekdays(ids, calendar: calendar)
            return Suggestion(plan: plan, names: days.map { String(WeekScheduleView.names[$0 - 1].prefix(3)) },
                              index: days.firstIndex(of: calendar.component(.weekday, from: slot.date)) ?? 0,
                              place: name(slot.date, calendar: calendar), canSkip: upcoming.count > 1, slot: slot, upcoming: upcoming)
        }
        let nextID = UpNext.next(ordered.map(\.id), lastLogged: summary.lastLogged, skipped: UpNext.decode(skipRaw))
        guard let index = ordered.firstIndex(where: { $0.id == nextID }) else { return nil }
        return Suggestion(plan: ordered[index], names: ordered.map(\.title), index: index,
                          place: ordered.count > 1 ? "Day \(index + 1) of \(ordered.count)" : "", canSkip: ordered.count > 1)
    }

    /// The day Skip would bring next.
    private func following(_ next: Suggestion, _ ordered: [TrainingPlan]) -> TrainingPlan? {
        guard next.canSkip else { return nil }
        if let slot = next.slot {
            let after = WeekSchedule.next(next.upcoming, skipped: WeekSchedule.skipping(slot, of: next.upcoming))
            return ordered.first { $0.id == after?.planID }
        }
        return ordered.isEmpty ? nil : ordered[(next.index + 1) % ordered.count]
    }

    private func name(_ date: Date, calendar: Calendar) -> String {
        let day = WeekScheduleView.names[calendar.component(.weekday, from: date) - 1]
        switch calendar.dateComponents([.day], from: today, to: date).day ?? 0 {
        case ...0: return "Today"
        case 1: return "Tomorrow"
        case 2..<7: return day
        default: return "Next \(day)"
        }
    }

    private func upNextCard(_ next: Suggestion) -> some View {
        let plan = next.plan
        let stored = try? plan.items()
        let sets = (stored ?? []).reduce(0) { $0 + $1.sets }
        let exercises = lines[plan.id] ?? []
        // The slot as well, as the weekly schedule can have the same day twice in a row.
        let place = "\(plan.id)|\(next.slot?.date.timeIntervalSince1970 ?? 0)"
        let arriving = AnyTransition.arriving(forward: movedOn, reduce: reduceMotion)
        return Panel {
            AdaptiveRow(spacing: 2, alignment: .firstTextBaseline) {
                Text("Up next").font(.footnote.weight(.semibold)).foregroundStyle(accent.accent)
                FillingSpace()
                if !next.place.isEmpty {
                    Text(next.place).font(.footnote).foregroundStyle(DashboardStyle.secondary)
                        .contentTransition(.opacity)
                }
            }
            .accessibilityElement(children: .combine)
            ZStack(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(plan.title).font(.largeTitle.weight(.bold)).accessibilityAddTraits(.isHeader)
                    Text(stored == nil ? "Couldn’t read this day’s exercises" : nextMeta(sets: sets, last: summary.lastByPlan[plan.id])).font(.subheadline).foregroundStyle(DashboardStyle.secondary)
                }
                .id(place)
                .transition(arriving)
            }
            .padding(.top, -6)
            if next.names.count > 1 { DayStrip(names: next.names, current: next.index) }
            if !exercises.isEmpty && !textSize.isAccessibilitySize {
                ZStack(alignment: .topLeading) { exerciseLines(exercises).id(place).transition(arriving) }
            }
            AdaptiveRow(spacing: 8) {
                Button("Start \(plan.title)") { openedDay = plan }
                    .buttonStyle(DashboardAction())
                    .accessibilityIdentifier("home.start")
                if next.canSkip {
                    Button("Skip") { skip(next) }
                        .buttonStyle(DashboardAction(primary: false))
                        .frame(maxWidth: textSize.isAccessibilitySize ? .infinity : 96)
                        .accessibilityHint("Suggests the following day instead")
                }
            }
        }
    }

    private func exerciseLines(_ lines: [UpNextLine]) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(lines.prefix(3)) { line in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(line.name)
                    Spacer(minLength: 4)
                    Text(line.prescription).foregroundStyle(DashboardStyle.secondary).numeric().fixedSize()
                    if let weight = line.weight {
                        Text(weight).fontWeight(.semibold).numeric().fixedSize().frame(minWidth: 62, alignment: .trailing)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            if lines.count > 3 { Text("and \(lines.count - 3) more").foregroundStyle(DashboardStyle.secondary) }
        }
        .font(.subheadline)
    }

    private func nextMeta(sets: Int, last: Date?) -> String {
        let count = "\(sets) \(sets == 1 ? "set" : "sets")"
        guard loaded else { return count }
        return count + ", " + (last.map { "last done " + $0.formatted(.relative(presentation: .named).locale(.australian)) } ?? "not done yet")
    }

    private func skip(_ next: Suggestion) {
        Haptic.tick()
        withAnimation(Motion.bar(reduceMotion)) {
            movedOn = true
            skipped = Skip(title: next.plan.title, before: skipRaw, weekBefore: weekSkip)
            if let slot = next.slot {
                weekSkip = WeekSchedule.skipping(slot, of: next.upcoming)?.timeIntervalSince1970 ?? 0
            } else {
                skipRaw = UpNext.encode(UpNext.Mark(planID: next.plan.id, date: .now))
            }
        }
    }

    private func undoSkip(_ skip: Skip) {
        withAnimation(Motion.bar(reduceMotion)) {
            movedOn = false
            skipRaw = skip.before
            weekSkip = skip.weekBefore
            skipped = nil
        }
    }

    // MARK: This week

    /// The goal, the days and the numbers, each only if it is on in Home layout.
    private func weekCard(_ cards: [HomeCard]) -> some View {
        Panel {
            ForEach(Array(cards.enumerated()), id: \.element) { index, card in
                if index > 0 && card == .quickStats { Divider() }
                switch card {
                case .weeklyGoal: goal
                case .thisWeek: weekDays
                default: quickStats
                }
            }
        }
    }

    private var goal: some View {
        let goal = weekShown ? week.goal : max(1, custom.weeklyGoal)
        let done = week.sessions
        let left = goal - done
        let size: CGFloat = textSize.isAccessibilitySize ? 92 : 68
        // Beside the ring, the largest text would break in the middle of words.
        let layout = textSize >= .accessibility3 ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(spacing: 16))
        return layout {
            ZStack {
                Circle().stroke(DashboardStyle.field, lineWidth: 9)
                Circle().trim(from: 0, to: ring)
                    .stroke(DashboardStyle.highlightColour, style: StrokeStyle(lineWidth: 9, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text("\(done)/\(goal)").font(.headline.weight(.bold)).numeric().rolls(Double(done))
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            }
            .padding(4.5)
            .frame(width: size, height: size)
            VStack(alignment: .leading, spacing: 3) {
                Text(left > 0 ? "\(left) \(left == 1 ? "session" : "sessions") to go this week" : "Goal met this week").font(.headline)
                if summary.streakWeeks > 1 {
                    Text("\(summary.streakWeeks) weeks in a row").font(.footnote).foregroundStyle(DashboardStyle.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Weekly goal: \(done) of \(goal) sessions")
    }

    private var quickStats: some View {
        AdaptiveRow(spacing: 10) {
            Figure(label: "Sets", value: "\(summary.weekSets)")
            Figure(label: "Volume", value: ProgressReview.mass(summary.weekVolume))
            Figure(label: "Streak", value: "\(summary.streakWeeks) wk")
                .accessibilityLabel("Streak, \(summary.streakWeeks) \(summary.streakWeeks == 1 ? "week" : "weeks")")
        }
    }

    private var weekDays: some View {
        let calendar = TrainingWeek.calendar
        let today = calendar.startOfDay(for: .now)
        let start = calendar.dateInterval(of: .weekOfYear, for: .now)?.start ?? today
        let days = (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
        return HStack(spacing: 4) {
            ForEach(days, id: \.self) { day in
                let trained = week.days.contains(day)
                let isToday = day == today
                VStack(spacing: 5) {
                    Text(day.formatted(.australian.weekday(.narrow))).font(.footnote.weight(.semibold))
                        .foregroundStyle(isToday ? Color.primary : DashboardStyle.secondary)
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    ZStack {
                        if trained {
                            Circle().fill(DashboardStyle.highlightColour)
                                .transition(reduceMotion ? .opacity : .scale(scale: 0.5).combined(with: .opacity))
                        }
                        if isToday || !trained {
                            Circle().strokeBorder(isToday ? accent.accent : DashboardStyle.border, lineWidth: isToday ? 2 : 1.5)
                        }
                        TickShape().trim(from: 0, to: trained ? 1 : 0)
                            .stroke(DashboardStyle.highlightInk, style: StrokeStyle(lineWidth: 2.3, lineCap: .round, lineJoin: .round))
                            .frame(width: 11, height: 8.5)
                            .animation(Motion.tick(reduceMotion), value: trained)
                    }
                    .frame(width: 30, height: 30)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(day.formatted(.australian.weekday(.wide))), \(trained ? "trained" : "no workout")")
            }
        }
    }

    // MARK: Other cards

    private var weightCard: some View {
        Panel(inset: 14) {
            AdaptiveRow(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(summary.weight.map { "\($0.kilograms.formatted(.number.precision(.fractionLength(0...1)))) kg" } ?? "No weigh-ins")
                        .font(.title3.weight(.bold)).numeric()
                    Text("Body weight").font(.footnote).foregroundStyle(DashboardStyle.secondary)
                }
                Spacer(minLength: 0)
                if let rate = summary.weight?.perWeek {
                    Text("\(rate.formatted(.number.precision(.fractionLength(1)).sign(strategy: .always())).withMinusSigns) kg a week")
                        .font(.subheadline).numeric().foregroundStyle(DashboardStyle.secondary)
                } else if let date = summary.weight?.date {
                    Text(date.formatted(.australian.day().month(.abbreviated))).font(.footnote).foregroundStyle(DashboardStyle.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var recordCard: some View {
        Panel(inset: 14) {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: "trophy.fill").font(.title3).foregroundStyle(DashboardStyle.highlightColour)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    if let record = summary.record {
                        Text("\(record.name) \(record.kilograms.kilogramText) kg").font(.headline).numeric()
                        Text("Latest record, \(record.date.formatted(.australian.day().month(.abbreviated)))")
                            .font(.footnote).foregroundStyle(DashboardStyle.secondary)
                    } else {
                        Text("No tested maxes yet").font(.headline)
                        Text("Log one on the 1RM tab").font(.footnote).foregroundStyle(DashboardStyle.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func allDays(_ ordered: [TrainingPlan], nextID: UUID?) -> some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 8, alignment: .top), count: textSize.isAccessibilitySize ? 1 : 2)
        return VStack(alignment: .leading, spacing: 6) {
            HeadingRow(title: "All days") {
                if ordered.count > 1 {
                    Button { reordering = true } label: {
                        Text("Edit order").font(.subheadline).foregroundStyle(accent.accent).frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(PressStyle())
                }
            }
            .padding(.horizontal, 4)
            LazyVGrid(columns: columns, spacing: 8) {
                ForEach(ordered) { plan in dayTile(plan, isNext: plan.id == nextID) }
            }
        }
    }

    private func dayTile(_ plan: TrainingPlan, isNext: Bool) -> some View {
        let stored = try? plan.items()
        let items = stored ?? []
        let sets = items.reduce(0) { $0 + $1.sets }
        let last = summary.lastByPlan[plan.id]
        let details = Set(custom.tileDetails)
        let style = custom.style(for: plan)
        let radius = DashboardStyle.radius(16)
        let marked = isNext && details.contains(.nextBadge)
        var counts: [String] = []
        if details.contains(.exercises) { counts.append("\(items.count) \(items.count == 1 ? "exercise" : "exercises")") }
        if details.contains(.sets) { counts.append("\(sets) \(sets == 1 ? "set" : "sets")") }
        if stored == nil { counts = ["Couldn’t read this day"] }
        return Button {
            openedDay = plan
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    if custom.dayColours {
                        Image(systemName: style.icon).font(.subheadline.weight(.bold)).foregroundStyle(style.colour.colour)
                            .frame(minWidth: 20).accessibilityHidden(true)
                    }
                    Text(plan.title).font(.headline).foregroundStyle(Color.primary)
                    Spacer(minLength: 0)
                    if marked { Text("Next").font(.footnote.weight(.semibold)).foregroundStyle(accent.accent) }
                }
                if !counts.isEmpty { Text(counts.joined(separator: ", ")) }
                if details.contains(.lastDate) {
                    Text(last?.formatted(.australian.weekday(.abbreviated).day().month(.abbreviated)) ?? (loaded ? "Not done yet" : " "))
                }
                if details.contains(.topSet), let top = summary.topSetByPlan[plan.id] { Text(top).numeric() }
            }
            .font(.footnote).foregroundStyle(DashboardStyle.secondary)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, minHeight: tileHeight, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(DashboardStyle.surface, in: RoundedRectangle(cornerRadius: radius))
            .overlay {
                if marked {
                    RoundedRectangle(cornerRadius: radius).strokeBorder(accent.accent, lineWidth: 2).allowsHitTesting(false)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: radius))
        }
        .buttonStyle(PressStyle())
        .accessibilityIdentifier("programme.day." + plan.title)
    }
}

/// One part for each day, with the suggested one filled. Skip slides the fill along to the next.
private struct DayStrip: View {
    let names: [String]
    let current: Int
    @Environment(\.appAccent) private var accent

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { space in
                let gap: CGFloat = names.count > 10 ? 3 : 6
                let width = max(0, (space.size.width - gap * CGFloat(names.count - 1)) / CGFloat(names.count))
                ZStack(alignment: .leading) {
                    HStack(spacing: gap) {
                        ForEach(names.indices, id: \.self) { _ in Capsule().fill(DashboardStyle.field) }
                    }
                    Capsule().fill(accent.accent).frame(width: width).offset(x: CGFloat(current) * (width + gap))
                }
            }
            .frame(height: 6)
            // Names only if every one fits under its own part.
            if names.count <= 7 { ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    ForEach(names.indices, id: \.self) { index in
                        ZStack {
                            ForEach(names.indices, id: \.self) { Text(names[$0]).hidden() }
                            Text(names[index]).foregroundStyle(index == current ? accent.accent : DashboardStyle.secondary)
                        }
                        .fixedSize()
                        .frame(maxWidth: .infinity)
                    }
                }
                .font(.caption.weight(.semibold))
                .padding(.top, 5)
                Color.clear.frame(height: 0)
            } }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(names.indices.contains(current) ? "\(names[current]), \(current + 1) of \(names.count)" : "")
        .accessibilityIdentifier("home.dayStrip")
    }
}

private struct DayOrderEditor: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(ProgrammeDayOrder.preferenceKey) private var dayOrder = ""
    @State private var plans: [TrainingPlan]

    init(plans: [TrainingPlan]) {
        _plans = State(initialValue: plans)
    }

    var body: some View {
        NavigationStack {
            ThemedList {
                Section {
                    ForEach(plans) { plan in Text(plan.title) }
                        .onMove { plans.move(fromOffsets: $0, toOffset: $1) }
                } footer: {
                    Note(Appearance.shared.custom.week.on ? "All days shows this order. Up next follows your weekly schedule, in Settings, Program days."
                                                          : "Up next follows this order after the last day you logged.")
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Day order")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        dayOrder = ProgrammeDayOrder.preference(plans)
                        dismiss()
                    }
                }
            }
        }
    }
}
