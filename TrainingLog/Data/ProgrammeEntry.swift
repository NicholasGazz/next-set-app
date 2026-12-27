import Foundation

struct SetHistory {
    var last: [Int: LoggedSet] = [:]
    var bestAtLoad: [Int: [Double: Int]] = [:]
    /// Reps the last time each weight was lifted in each set. The target is one more.
    var lastAtLoad: [Int: [Double: Int]] = [:]

    func best(for index: Int, entry: LoggedSet) -> Int? {
        guard !entry.mode.usesLoad || entry.kilograms != nil else { return nil }
        return bestAtLoad[index]?[entry.mode.usesLoad ? entry.kilograms ?? 0 : 0]
    }

    func last(for index: Int, entry: LoggedSet) -> Int? {
        guard !entry.mode.usesLoad || entry.kilograms != nil else { return nil }
        return lastAtLoad[index]?[entry.mode.usesLoad ? entry.kilograms ?? 0 : 0]
    }
}

enum ProgrammeEntry {
    static func comparisons(_ exercise: WorkoutExercise, history: [WorkoutSession]) -> SetHistory {
        dayHistory(for: [exercise], sessions: history)[exercise.key]?[exercise.mode]?.comparisons ?? SetHistory()
    }

    struct MovementHistory {
        var comparisons = SetHistory()
        var previous: [LoggedSet] = []
    }

    static func dayHistory(for exercises: [WorkoutExercise], sessions: [WorkoutSession],
                           before date: Date = .now) -> [String: [ExerciseMetric: MovementHistory]] {
        let wanted = Dictionary(grouping: exercises, by: \.key).mapValues { Set($0.map(\.mode)) }
        var result: [String: [ExerciseMetric: MovementHistory]] = [:]
        var lastDone: [String: [ExerciseMetric: [Int: [Double: Date]]]] = [:]
        for session in sessions.sorted(by: { $0.startedAt > $1.startedAt }) {
            guard let end = session.finishedAt, let movements = try? session.exercises() else { continue }
            var latest: [String: [ExerciseMetric: [LoggedSet]]] = [:]
            for movement in movements where movement.isDeload != true {
                let key = movement.key
                guard let modes = wanted[key] else { continue }
                if end <= date {
                    for entry in movement.sets where modes.contains(entry.mode) && entry.completedAt != nil && entry.canComplete {
                        if result[key]?[entry.mode]?.previous.isEmpty != false {
                            latest[key, default: [:]][entry.mode, default: []].append(entry)
                        }
                    }
                }
                guard modes.contains(movement.mode) else { continue }
                let comparable = movement.sets.filter { $0.kind == .working || $0.kind == .failure }
                for (fallback, entry) in comparable.enumerated() {
                    guard entry.mode == movement.mode, entry.completedAt != nil, entry.canComplete,
                          let reps = Int(entry.reps) else { continue }
                    let index = entry.programmeSetIndex ?? fallback
                    let load = entry.mode.usesLoad ? (entry.kilograms ?? 0) : 0
                    if (entry.completedAt ?? .distantPast) > (result[key]?[entry.mode]?.comparisons.last[index]?.completedAt ?? .distantPast) {
                        result[key, default: [:]][entry.mode, default: MovementHistory()].comparisons.last[index] = entry
                    }
                    let done = entry.completedAt ?? .distantPast
                    if done > lastDone[key]?[entry.mode]?[index]?[load] ?? .distantPast {
                        lastDone[key, default: [:]][entry.mode, default: [:]][index, default: [:]][load] = done
                        result[key, default: [:]][entry.mode, default: MovementHistory()].comparisons.lastAtLoad[index, default: [:]][load] = reps
                    }
                    let best = result[key]?[entry.mode]?.comparisons.bestAtLoad[index]?[load] ?? 0
                    if reps > best {
                        result[key, default: [:]][entry.mode, default: MovementHistory()].comparisons.bestAtLoad[index, default: [:]][load] = reps
                    }
                }
            }
            for (key, modes) in latest {
                for (mode, sets) in modes { result[key, default: [:]][mode, default: MovementHistory()].previous = sets }
            }
        }
        return result
    }

    static func target(_ exercise: WorkoutExercise, index: Int, history: SetHistory) -> Int {
        guard exercise.sets.indices.contains(index) else { return exercise.lowerReps ?? 8 }
        return target(exercise, slot: index, entry: exercise.sets[index], history: history)
    }

    /// One more than the last time at this weight in this set, even outside the rep range. The bottom of the
    /// range when the weight is new, and on deload days.
    static func target(_ exercise: WorkoutExercise, slot: Int, entry: LoggedSet, history: SetHistory) -> Int {
        guard exercise.isDeload != true, let last = history.last(for: slot, entry: entry) else { return exercise.lowerReps ?? 8 }
        return last + 1
    }

    /// The weight a set opens with on the logging screen. A planned weight is a starting point:
    /// once the exercise has been logged on this program day, each set opens at what was lifted
    /// there last time, until the planned weight is changed again. With no planned weight, it opens at
    /// the last time on this day, or on any day if it hasn't been logged here.
    /// `lastHere` is that workout's sets by row. `past` is the exercise's history.
    static func openingWeight(_ item: PlanMovement, row: Int, lastHere: [Int: LoggedSet], past: SetHistory) -> String {
        if let percent = item.deloadPercent {
            guard item.weight.isEmpty else { return item.weight }
            guard let usual = past.last[row]?.kilograms ?? past.last[0]?.kilograms else { return "" }
            return item.metric == .assisted ? usual.kilogramText
                : scaledLoad(usual, percent: percent, increment: item.rule?.increment ?? 0.1)
        }
        // A set skipped last time follows the one before it.
        let nearest = lastHere.keys.filter { $0 <= row }.max() ?? lastHere.keys.min()
        let here = nearest.flatMap { lastHere[$0]?.kilograms?.kilogramText }
        guard !item.weight.isEmpty else { return here ?? past.last[row]?.weight ?? "" }
        let planned = item.weightSetAt ?? .distantPast
        guard let logged = lastHere.values.compactMap(\.completedAt).max(), logged >= planned else { return item.weight }
        return here ?? item.weight
    }

    static func deloadItems(_ items: [PlanMovement], percent: Int) -> [PlanMovement] {
        items.map { item in
            var copy = item
            copy.id = UUID()
            copy.sets = max(1, Int((Double(item.sets) * 0.67).rounded(.down)))
            copy.deloadPercent = percent
            let increment = item.rule?.increment ?? 0.1
            copy.rule = ProgressionRule(method: .manual, increment: increment)
            if (item.metric ?? .load).usesLoad && item.metric != .assisted,
               let kg = LoggedSet(weight: item.weight).kilograms {
                copy.weight = scaledLoad(kg, percent: percent, increment: increment)
            }
            return copy
        }
    }

    static func scaledLoad(_ kg: Double, percent: Int, increment: Double = 0.1) -> String {
        let step = increment.isFinite && increment > 0 ? increment : 0.1
        let target = kg * (Double(percent) / 100)
        let multiples = target / step
        guard multiples.isFinite else { return target.kilogramText }
        // A deload must never suggest more than the original working weight.
        let rounded = max(1, multiples.rounded()) * step
        return min(kg, rounded).kilogramText
    }

    static func completed(_ exercises: [WorkoutExercise], at date: Date) -> [WorkoutExercise] {
        exercises.compactMap { exercise in
            var saved = exercise
            saved.sets = exercise.sets.enumerated().compactMap { index, value in
                guard value.canComplete else { return nil }
                var entry = value
                entry.completedAt = date
                entry.programmeSetIndex = index
                return entry
            }
            return saved.sets.isEmpty ? nil : saved
        }
    }
}
