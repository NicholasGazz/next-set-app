import Foundation

enum ProgressionMethod: String, Codable, CaseIterable, Identifiable {
    case manual = "Manual", double = "Double progression", linear = "Linear progression"
    case percentage = "Percentage of 1RM", reserve = "Reps in reserve"
    var id: Self { self }
}

struct ProgressionRule: Codable, Equatable {
    var method = ProgressionMethod.manual
    var increment = 2.5
    var percent = 75
    var reserve = 2
    var measuredMax: Double?

    var valid: Bool {
        increment.isFinite && increment > 0 && (1...100).contains(percent) && (0...10).contains(reserve)
            && (measuredMax.map { $0.isFinite && $0 > 0 } ?? true)
    }
}

struct LoadSuggestion {
    let kg: Double?
    let reason: String
}

enum Progression {
    static func previous(_ exercise: WorkoutExercise, in sessions: [WorkoutSession], before date: Date) -> [LoggedSet] {
        for session in sessions.sorted(by: { $0.startedAt > $1.startedAt }) {
            guard let end = session.finishedAt, end <= date,
                  let entries = try? session.exercises() else { continue }
            let sets = entries.filter { $0.key == exercise.key && $0.isDeload != true }.flatMap(\.sets)
                .filter { $0.mode == exercise.mode && $0.completedAt != nil && $0.canComplete }
            if !sets.isEmpty { return sets }
        }
        return []
    }

    /// Sets marked Failure count as working sets. `formula` is the 1RM estimate chosen in Settings.
    static func suggestion(for exercise: WorkoutExercise, previous: [LoggedSet],
                           formula: OneRMFormula = .epley) -> LoadSuggestion? {
        guard exercise.mode == .load || exercise.mode == .added, let rule = exercise.rule,
              rule.valid, rule.method != .manual else { return nil }
        let sets = previous.filter { $0.mode == exercise.mode && $0.kind.isWorking && $0.completedAt != nil && $0.canComplete }
        if rule.method == .percentage {
            guard exercise.mode == .load else { return nil }
            let point = StrengthPoint(id: exercise.id, date: .now, sets: sets)
            let estimate = formula.value(epley: point.estimatedMax, brzycki: point.brzyckiMax)
            guard let maximum = rule.measuredMax ?? estimate else {
                return LoadSuggestion(kg: nil, reason: "Enter a tested 1RM or log a working set of 1–10 reps.")
            }
            let value = maximum * Double(rule.percent) / 100
            let rounded = max(1, (value / rule.increment).rounded()) * rule.increment
            let source = rule.measuredMax == nil ? "last session’s 1RM estimate" : "entered 1RM"
            return LoadSuggestion(kg: rounded, reason: "\(rule.percent)% of your \(source), rounded to \(rule.increment.formatted()) kg.")
        }
        let required = exercise.targetSets ?? exercise.sets.filter { $0.kind.isWorking }.count
        // Sets added on top of the plan count in Stats, but don't decide the next weight.
        let prescribed = sets.filter { ($0.programmeSetIndex ?? 0) < required }
        guard required > 0, prescribed.count >= required, let load = prescribed.first?.kilograms,
              prescribed.allSatisfy({ $0.kilograms == load }) else {
            return LoadSuggestion(kg: nil, reason: "Log the prescribed working sets at one load to get a suggestion.")
        }
        let target = rule.method == .double ? exercise.upperReps ?? 12 : exercise.lowerReps ?? 8
        let reached = prescribed.allSatisfy { (Int($0.reps) ?? 0) >= target }
        // Nothing is left in reserve after a set to failure, so it doesn't need to be recorded.
        let reserves: [Int?] = prescribed.map { $0.rir ?? ($0.kind == .failure ? 0 : nil) }
        if rule.method == .reserve && reserves.contains(nil) {
            return LoadSuggestion(kg: nil, reason: "Record reps in reserve on each working set to get a suggestion.")
        }
        let ready = reached && (rule.method != .reserve || reserves.allSatisfy { ($0 ?? -1) >= rule.reserve })
        return LoadSuggestion(kg: ready ? load + rule.increment : load,
                              reason: ready ? "All working sets met the target. Suggested increase: \(rule.increment.formatted()) kg."
                                            : "Repeat the last load while you work towards the target.")
    }
}
