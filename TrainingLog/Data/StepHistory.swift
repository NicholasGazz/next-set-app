import Foundation

enum StepRange: String, CaseIterable, Identifiable {
    case week = "Week", month = "Month", halfYear = "6 months"

    var id: Self { self }
    var days: Int {
        switch self {
        case .week: 7
        case .month: 30
        case .halfYear: 182
        }
    }
    /// Six months has a bar for each week instead of each day.
    var daysPerBar: Int { self == .halfYear ? 7 : 1 }
    var words: String {
        switch self {
        case .week: "7 days"
        case .month: "30 days"
        case .halfYear: "6 months"
        }
    }
}

/// What the steps graph shows for one stretch of days, with weigh-ins from the same days.
struct StepHistory {
    struct Bar: Identifiable, Equatable {
        /// Place on the graph, from 0.
        let id: Int
        let start: Date
        /// The bar's last day.
        let end: Date
        /// Steps a day. Nil if Health has none.
        let steps: Double?
        let kilograms: Double?
        let isToday: Bool
        /// Place from the right-hand end, from 0. A day keeps it when a longer or shorter stretch is shown, so the
        /// graph can move the same bar to its new place and bring earlier ones in beside it.
        let fromEnd: Int
    }

    let range: StepRange
    let bars: [Bar]
    /// Steps a day over whole days that have any, so not today.
    let average: Double?
    /// The same for the stretch before. Nil if fewer than half its days have steps.
    let averageBefore: Double?
    /// Whether there is anything to go back to.
    let hasEarlier: Bool
    let weightTrend: WeightTrend?

    /// `page` 0 ends today, 1 is the stretch before that, and so on.
    /// `steps` holds the steps of each day by the start of the day, as read for `dates`.
    init(_ range: StepRange, page: Int, steps: [Date: Double], weights: [(date: Date, kg: Double)],
         now: Date = .now, calendar: Calendar = .current) {
        self.range = range
        let today = calendar.startOfDay(for: now)
        func day(_ ago: Int) -> Date { calendar.date(byAdding: .day, value: -ago, to: today) ?? today }
        func mean(_ values: [Double]) -> Double? { values.isEmpty ? nil : values.reduce(0, +) / Double(values.count) }
        /// Days `newest` to `oldest` ago that are over and have steps.
        func whole(_ newest: Int, _ oldest: Int) -> [Double] { (newest...oldest).filter { $0 > 0 }.compactMap { steps[day($0)] } }

        let newest = page * range.days
        let first = day(newest + range.days - 1), last = day(newest)
        let after = calendar.date(byAdding: .day, value: 1, to: last) ?? now
        let shown = weights.filter { $0.date >= first && $0.date < after }
        let byDay = Dictionary(grouping: shown) { calendar.startOfDay(for: $0.date) }

        let size = range.daysPerBar
        bars = (0..<range.days / size).map { index in
            let oldest = newest + range.days - 1 - index * size
            let end = oldest - size + 1
            let weighed = (end...oldest).flatMap { byDay[day($0)] ?? [] }.map(\.kg)
            return Bar(id: index, start: day(oldest), end: day(end),
                       steps: size == 1 ? steps[day(end)] : mean(whole(end, oldest)),
                       kilograms: mean(weighed), isToday: size == 1 && end == 0,
                       fromEnd: range.days / size - 1 - index)
        }
        average = mean(whole(newest, newest + range.days - 1))
        let before = whole(newest + range.days, newest + 2 * range.days - 1)
        averageBefore = before.count * 2 >= range.days ? mean(before) : nil
        hasEarlier = !before.isEmpty
        weightTrend = WeightTrend(samples: shown, days: range.days, now: page == 0 ? now : after.addingTimeInterval(-1),
                                  calendar: calendar)
    }

    /// The days to read: the stretch shown and the one before it.
    static func dates(_ range: StepRange, page: Int, now: Date = .now, calendar: Calendar = .current) -> DateInterval {
        let today = calendar.startOfDay(for: now)
        let start = calendar.date(byAdding: .day, value: 1 - (page + 2) * range.days, to: today) ?? today
        let end = calendar.date(byAdding: .day, value: 1 - page * range.days, to: today) ?? now
        return DateInterval(start: start, end: max(start, end))
    }

    var isEmpty: Bool { bars.allSatisfy { $0.steps == nil } }

    // MARK: Axes

    /// The top of the steps axis: a round number above the highest bar.
    var top: Double {
        let highest = bars.compactMap(\.steps).max() ?? 0
        let step = Self.gap(for: highest)
        return max(step, (highest / step).rounded(.up) * step)
    }

    var stepTicks: [Double] { Array(stride(from: 0, through: top, by: Self.gap(for: top))) }

    private static func gap(for highest: Double) -> Double { highest > 40_000 ? 20_000 : highest > 20_000 ? 10_000 : 5_000 }

    /// Bottom, middle and top of the weight axis, in whole or half kilograms.
    var weightTicks: [Double] {
        let weights = bars.compactMap(\.kilograms)
        guard let low = weights.min(), let high = weights.max() else { return [] }
        var bottom = low.rounded(.down), top = high.rounded(.up)
        if top == bottom {
            top += 1
            bottom -= 1
        }
        return [bottom, (bottom + top) / 2, top]
    }

    /// The bars that have a date under them.
    func labelled(calendar: Calendar = .current) -> [Int] {
        switch range {
        case .week:
            return bars.map(\.id)
        case .month:
            return bars.map(\.id).filter { $0 % 7 == 3 }
        case .halfYear:
            // The first bar that starts in each month, unless the month is half over or the graph ends.
            return bars.indices.dropLast().filter { i in
                let month = calendar.component(.month, from: bars[i].start)
                let isNew = i == 0 || calendar.component(.month, from: bars[i - 1].start) != month
                return isNew && calendar.component(.day, from: bars[i].start) < 15
            }
        }
    }

    // MARK: Trends

    /// Percent more or fewer steps a day than the stretch before. Under 3% counts as no change.
    private var change: Int? {
        guard let average, let averageBefore, averageBefore > 0 else { return nil }
        return Int(((average / averageBefore - 1) * 100).rounded())
    }

    var trendTitle: String {
        var parts: [String] = []
        if let change { parts.append(abs(change) < 3 ? "Steps steady" : change > 0 ? "Steps up" : "Steps down") }
        switch weightTrend?.direction {
        case .up: parts.append("weight up")
        case .down: parts.append("weight down")
        case .steady: parts.append("weight steady")
        case nil: break
        }
        guard let first = parts.first else { return "Not enough to compare yet" }
        return ([first.prefix(1).uppercased() + first.dropFirst()] + parts.dropFirst()).joined(separator: ", ")
    }

    var trendText: String {
        var parts: [String] = []
        if let average {
            var text = "Steps: \(Self.count(average)) a day"
            if let change {
                text += abs(change) < 3 ? ", about the same as" : ", \(abs(change))% \(change > 0 ? "more" : "fewer") than"
                text += " the \(range.words) before"
            }
            parts.append(text + ".")
        }
        if let weightTrend {
            let rate = weightTrend.kilogramsPerWeek
            let sign = rate > 0 ? "+" : "−"
            parts.append(weightTrend.direction == .steady ? "Weight: changing less than 0.1 kg per week."
                         : "Weight: \(sign)\(String(format: "%.1f", abs(rate))) kg per week.")
        } else {
            parts.append("Log weigh-ins on at least two of these days to see a weight trend.")
        }
        return parts.joined(separator: " ")
    }

    static func count(_ steps: Double) -> String { Int(steps.rounded()).formatted() }
}
