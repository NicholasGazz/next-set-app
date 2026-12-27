import Foundation
import SwiftData

enum ReviewSpan: String, CaseIterable, Identifiable {
    case week = "Week", month = "Month"
    var id: Self { self }
    var noun: String { self == .week ? "week" : "month" }
    var component: Calendar.Component { self == .week ? .weekOfYear : .month }
}

/// One week or month of training beside the one before it. It is worked out from the saved
/// summaries each time it's shown, so there is nothing extra to store or keep in step.
struct ProgressReview {
    struct Totals: Equatable {
        var sessions = 0
        var sets = 0
        var volume = 0.0
    }

    struct Bar: Identifiable {
        /// What stays the same bar on the graph from one period to the next. A weekday keeps its place each week,
        /// so its bar grows or shrinks. A month is the same month wherever it is, so its bar slides along.
        let id: Int
        let start: Date
        let volume: Double
    }

    struct Lift: Identifiable {
        let key: String
        let name: String
        /// The set behind the estimate, for example "100 kg × 6".
        let bestSet: String
        let estimate: Double
        /// Nil when the lift wasn't done in the period before.
        let change: Double?
        var id: String { key }
        var wentUp: Bool { (change ?? 0) >= ProgressReview.tolerance }
    }

    struct Stall: Identifiable {
        let key: String
        let name: String
        let bestSet: String
        /// The latest session matched the best one, rather than falling below it.
        let matched: Bool
        let weeks: Int
        let sessions: Int
        var id: String { key }
    }

    struct Muscle: Identifiable {
        let slug: String
        let done: Int
        let target: Int
        var id: String { slug }
        var name: String { ExerciseCatalogue.label(slug) }
        var short: Int { max(0, target - done) }
    }

    struct BodyChange: Identifiable {
        let site: String
        let from: Double
        let to: Double
        var id: String { site }
    }

    let span: ReviewSpan
    let interval: DateInterval
    /// The whole week or month before.
    let previousInterval: DateInterval
    let inProgress: Bool
    var totals = Totals()
    /// The period before. While this one is still going, only the same number of days is counted.
    var previous = Totals()
    var averageWeight: Double?
    var previousWeight: Double?
    var bars: [Bar] = []
    var trainedDays: Set<Date> = []
    var lifts: [Lift] = []
    var stalls: [Stall] = []
    var muscles: [Muscle] = []
    var body: [BodyChange] = []
    /// There is a workout before this period.
    var hasEarlier = false

    /// Differences in estimated 1RM smaller than this are rounding.
    static let tolerance = 0.05
    static let stallWeeks = 3
    static let stallSessions = 3
    /// Older bests don't count, so coming back after a long break isn't flagged.
    static let stallWindowDays = 84
    static let monthsShown = 6

    // MARK: Loading

    static func load(_ span: ReviewSpan, containing date: Date, in context: ModelContext, now: Date = .now,
                     calendar: Calendar = TrainingWeek.calendar, settings: CustomSettings = Appearance.shared.custom,
                     targets: [String: Int] = [:]) throws -> ProgressReview? {
        guard let interval = calendar.dateInterval(of: span.component, for: date),
              let dayBefore = calendar.date(byAdding: .day, value: -1, to: interval.start),
              let previous = calendar.dateInterval(of: span.component, for: dayBefore) else { return nil }
        let inProgress = now < interval.end
        var review = ProgressReview(span: span, interval: interval, previousInterval: previous, inProgress: inProgress)
        let asOf = min(now, interval.end)

        var compared = previous
        if inProgress, let days = calendar.dateComponents([.day], from: interval.start, to: now).day,
           let end = calendar.date(byAdding: .day, value: days + 1, to: previous.start) {
            compared = DateInterval(start: previous.start, end: min(max(end, previous.start), previous.end))
        }

        let barStarts = Self.barStarts(span, interval: interval, calendar: calendar)
        let window = calendar.date(byAdding: .day, value: -stallWindowDays, to: asOf) ?? previous.start
        let first = min(previous.start, barStarts.first ?? previous.start, window)
        let rows = try SummaryTable.rows(in: DateInterval(start: first, end: interval.end), context: context)

        // Totals. Assistance takes weight off a lift, so it isn't weight moved.
        let from = previous.start, to = interval.end
        let starts = try context.fetch(FetchDescriptor<IndexedSession>(
            predicate: #Predicate { $0.startedAt >= from && $0.startedAt < to })).map(\.startedAt)
        func totals(_ range: DateInterval) -> Totals {
            var result = Totals(sessions: starts.filter { range.holds($0) }.count)
            for row in rows where range.holds(row.startedAt) {
                result.sets += row.setCount
                if row.metric != .assisted { result.volume += row.volume }
            }
            return result
        }
        review.totals = totals(interval)
        review.previous = totals(compared)
        review.trainedDays = Set(starts.filter { interval.holds($0) }.map { calendar.startOfDay(for: $0) })
        var volumes: [Date: Double] = [:]
        let unit: Calendar.Component = span == .week ? .day : .month
        for row in rows where row.metric != .assisted {
            if let start = calendar.dateInterval(of: unit, for: row.startedAt)?.start { volumes[start, default: 0] += row.volume }
        }
        review.bars = barStarts.enumerated().map { place, start in
            let month = calendar.component(.year, from: start) * 12 + calendar.component(.month, from: start)
            return Bar(id: span == .week ? place : month, start: start, volume: volumes[start] ?? 0)
        }

        // Lifts with an estimated 1RM. The lifts on the 1RM tab come first, then pinned ones.
        let loaded = rows.filter { $0.metric == .load }
        func estimate(_ row: ExerciseSummary) -> Double? {
            settings.formula.value(epley: row.estimatedMax, brzycki: row.brzyckiMax)
        }
        let current = Dictionary(grouping: loaded.filter { interval.holds($0.startedAt) }, by: \.exerciseKey)
        let before = Dictionary(grouping: loaded.filter { previous.holds($0.startedAt) }, by: \.exerciseKey)
        let main = settings.lifts.map(\.key) + settings.pinned
        func rank(_ key: String) -> Int { main.firstIndex(of: key) ?? main.count }
        func setCount(_ key: String) -> Int { (current[key] ?? []).reduce(0) { $0 + $1.setCount } }
        let names = try Self.names(Array(current.keys), settings: settings, in: context)
        let keys = current.keys.sorted { a, b in
            if rank(a) != rank(b) { return rank(a) < rank(b) }
            if setCount(a) != setCount(b) { return setCount(a) > setCount(b) }
            return a < b
        }
        for key in keys {
            guard let best = (current[key] ?? []).filter({ estimate($0) != nil })
                .max(by: { (estimate($0) ?? 0) < (estimate($1) ?? 0) }), let value = estimate(best) else { continue }
            let earlier = (before[key] ?? []).compactMap(estimate).max()
            let name = names[key] ?? key
            review.lifts.append(Lift(key: key, name: name,
                                     bestSet: try bestSet(key, in: best.sessionID, formula: settings.formula, context: context),
                                     estimate: value, change: earlier.map { value - $0 }))
            let recent = loaded.filter { $0.exerciseKey == key && $0.startedAt >= window && $0.startedAt < asOf }
            if let found = try findStall(key, name: name, rows: recent, estimate: estimate, formula: settings.formula,
                                         calendar: calendar, context: context) {
                review.stalls.append(found)
            }
        }

        if span == .week {
            let sets = MuscleSets.totals(summaries: rows, interval: interval)
            review.muscles = targets.filter { $0.value > 0 }
                .map { Muscle(slug: $0.key, done: sets[$0.key]?.direct ?? 0, target: $0.value) }
                .sorted { $0.name < $1.name }
        }

        let weighIns = try context.fetch(FetchDescriptor<WeighIn>(
            predicate: #Predicate { $0.recordedAt >= from && $0.recordedAt < to }))
        review.averageWeight = average(weighIns.filter { interval.holds($0.recordedAt) }.map(\.kilograms))
        review.previousWeight = average(weighIns.filter { previous.holds($0.recordedAt) }.map(\.kilograms))
        if span == .month {
            review.body = try bodyChanges(interval, sites: settings.measurementSites, in: context)
        }

        var oldest = FetchDescriptor<IndexedSession>(sortBy: [SortDescriptor(\IndexedSession.startedAt)])
        oldest.fetchLimit = 1
        review.hasEarlier = try context.fetch(oldest).first.map { $0.startedAt < interval.start } ?? false
        return review
    }

    /// The period to open first: the last finished one, or the current one if only it has workouts.
    static func latest(_ span: ReviewSpan, in context: ModelContext, now: Date = .now,
                       calendar: Calendar = TrainingWeek.calendar) throws -> Date {
        guard let current = calendar.dateInterval(of: span.component, for: now),
              let dayBefore = calendar.date(byAdding: .day, value: -1, to: current.start),
              let finished = calendar.dateInterval(of: span.component, for: dayBefore) else { return now }
        func count(_ range: DateInterval) throws -> Int {
            let start = range.start, end = range.end
            return try context.fetchCount(FetchDescriptor<IndexedSession>(
                predicate: #Predicate { $0.startedAt >= start && $0.startedAt < end }))
        }
        if try count(finished) == 0, try count(current) > 0 { return current.start }
        return finished.start
    }

    private static func barStarts(_ span: ReviewSpan, interval: DateInterval, calendar: Calendar) -> [Date] {
        switch span {
        case .week: return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: interval.start) }
        case .month: return (1 - monthsShown...0).compactMap { calendar.date(byAdding: .month, value: $0, to: interval.start) }
        }
    }

    /// The names on the 1RM tab, then the name each exercise was logged under.
    private static func names(_ keys: [String], settings: CustomSettings, in context: ModelContext) throws -> [String: String] {
        var names: [String: String] = [:]
        for row in try context.fetch(FetchDescriptor<IndexedExercise>(predicate: #Predicate { keys.contains($0.key) })) {
            names[row.key] = row.name
        }
        for lift in settings.lifts { names[lift.key] = lift.name }
        return names
    }

    private static func bestSet(_ key: String, in session: UUID, formula: OneRMFormula, context: ModelContext) throws -> String {
        let sets = try context.fetch(FetchDescriptor<IndexedWorkoutSet>(predicate: #Predicate {
            $0.sessionID == session && $0.exerciseKey == key
        })).filter { $0.counted && $0.metric == .load }
        func value(_ row: IndexedWorkoutSet) -> Double {
            let point = StrengthPoint(id: session, date: row.startedAt, sets: [row.loggedSet])
            return formula.value(epley: point.estimatedMax, brzycki: point.brzyckiMax) ?? 0
        }
        guard let best = sets.max(by: { value($0) < value($1) }), let kg = best.kilograms else { return "" }
        return "\(kg.kilogramText) kg × \(best.reps ?? 0)"
    }

    /// Flags a lift after three weeks and at least three sessions with no higher estimated 1RM.
    /// Planned deloads don't count as sessions. `rows` are in date order.
    private static func findStall(_ key: String, name: String, rows: [ExerciseSummary],
                                  estimate: (ExerciseSummary) -> Double?, formula: OneRMFormula, calendar: Calendar, context: ModelContext) throws -> Stall? {
        typealias Point = (row: ExerciseSummary, value: Double)
        let points: [Point] = rows.compactMap { row in
            guard let value = estimate(row) else { return nil }
            return (row: row, value: value)
        }
        guard let top = points.map(\.value).max(),
              let best = points.firstIndex(where: { $0.value >= top - tolerance }) else { return nil }
        func enough(_ later: [Point]) -> Int? {
            guard later.count >= stallSessions, let last = later.last,
                  let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: points[best].row.startedAt),
                                                     to: calendar.startOfDay(for: last.row.startedAt)).day,
                  days >= stallWeeks * 7 else { return nil }
            return days / 7
        }
        var later = Array(points[(best + 1)...])
        guard enough(later) != nil else { return nil }
        let since = points[best].row.startedAt
        let deloads = Set(try context.fetch(FetchDescriptor<IndexedWorkoutSet>(predicate: #Predicate {
            $0.exerciseKey == key && $0.isDeload == true && $0.startedAt >= since
        })).map(\.sessionID))
        later.removeAll { deloads.contains($0.row.sessionID) }
        guard let weeks = enough(later), let last = later.last else { return nil }
        return Stall(key: key, name: name,
                     bestSet: try bestSet(key, in: points[best].row.sessionID, formula: formula, context: context),
                     matched: last.value >= top - tolerance, weeks: weeks, sessions: later.count)
    }

    private static func average(_ values: [Double]) -> Double? {
        values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }

    /// The last measurement in the month beside the last one before it, or the month's first.
    private static func bodyChanges(_ interval: DateInterval, sites: [String], in context: ModelContext) throws -> [BodyChange] {
        let end = interval.end
        let rows = try context.fetch(FetchDescriptor<BodyMeasurement>(
            predicate: #Predicate { $0.date < end }, sortBy: [SortDescriptor(\BodyMeasurement.date)]))
        return sites.compactMap { site in
            let all = rows.filter { $0.site == site }
            let month = all.filter { interval.holds($0.date) }
            guard let last = month.last, let first = all.last(where: { $0.date < interval.start }) ?? month.first,
                  first.id != last.id else { return nil }
            return BodyChange(site: site, from: first.value, to: last.value)
        }
    }

    // MARK: Wording

    /// One or two plain sentences for Home.
    var finding: String {
        guard totals.sessions > 0 else {
            return inProgress ? "No workouts yet this \(span.noun)." : "No workouts that \(span.noun)."
        }
        var parts: [String] = []
        let up = lifts.filter(\.wentUp).map(\.name)
        if !up.isEmpty { parts.append(Self.list(up) + " went up.") }
        if stalls.count == 1, let stall = stalls.first {
            parts.append("\(stall.name) hasn’t gone up for \(stall.weeks) weeks.")
        } else if stalls.count > 1 {
            parts.append("\(stalls.count) lifts haven’t gone up for \(Self.stallWeeks) weeks or more.")
        }
        if parts.isEmpty {
            parts.append(lifts.contains { $0.change != nil } ? "No lift went up from the \(span.noun) before."
                                                             : "No lifts to compare with the \(span.noun) before.")
        }
        return parts.joined(separator: " ")
    }

    static func list(_ names: [String]) -> String {
        switch names.count {
        case 0: return ""
        case 1: return names[0]
        case 2, 3: return names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
        default: return names.prefix(2).joined(separator: ", ") + " and \(names.count - 2) other lifts"
        }
    }

    /// "14–20 December", "28 Dec – 3 Jan" or "November 2026".
    static func title(_ span: ReviewSpan, _ interval: DateInterval, now: Date = .now,
                      calendar: Calendar = TrainingWeek.calendar) -> String {
        if span == .month { return interval.start.formatted(.australian.month(.wide).year()) }
        let last = calendar.date(byAdding: .day, value: -1, to: interval.end) ?? interval.end
        let year = calendar.isDate(last, equalTo: now, toGranularity: .year) ? "" : " \(calendar.component(.year, from: last))"
        let firstDay = calendar.component(.day, from: interval.start), lastDay = calendar.component(.day, from: last)
        if calendar.isDate(interval.start, equalTo: last, toGranularity: .month) {
            return "\(firstDay)–\(lastDay) \(last.formatted(.australian.month(.wide)))\(year)"
        }
        return "\(firstDay) \(interval.start.formatted(.australian.month(.abbreviated))) – "
            + "\(lastDay) \(last.formatted(.australian.month(.abbreviated)))\(year)"
    }

    /// Tonnes from 1,000 kg, otherwise kilograms.
    static func mass(_ kilograms: Double) -> String {
        kilograms >= 1000 ? "\((kilograms / 1000).formatted(.number.precision(.fractionLength(1)))) t"
                          : "\(Int(kilograms.rounded())) kg"
    }

    /// The whole-number percentage change, or nil with nothing to compare.
    static func percent(_ value: Double, from old: Double) -> Int? {
        old > 0 ? Int(((value - old) / old * 100).rounded()) : nil
    }
}

private extension DateInterval {
    /// Unlike `contains`, the end belongs to the next period.
    func holds(_ date: Date) -> Bool { date >= start && date < end }
}
