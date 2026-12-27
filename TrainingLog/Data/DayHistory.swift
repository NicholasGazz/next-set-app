import Foundation
import SwiftData

/// What the logging screen shows under each set (last time, best at this load), its target and the
/// previous session's sets for load suggestions. Gives the same results as
/// `ProgrammeEntry.dayHistory`, but reads only the set table rows for the day's exercises
/// instead of decoding every workout.
enum DayHistory {
    /// Rows per exercise read to open the logging screen: enough for the last few workouts,
    /// so last time, planned weights and the previous sets are right straight away.
    /// Best and last at each load need every row and are read afterwards in the background.
    static let firstViewLimit = 40

    /// `current` is the workout being logged. It is left out, so its own saved sets never show as
    /// last time, or as the best to beat.
    /// `day` is the program day being logged. Last time and the previous sets come from that day if the
    /// exercise has been logged on it, so A and B days keep their own. So does the last time at each load, which
    /// the target is built on. Best at a load covers every day.
    static func load(for exercises: [WorkoutExercise], in context: ModelContext, limit: Int? = nil,
                     excluding current: UUID? = nil, on day: UUID? = nil)
        throws -> [String: [ExerciseMetric: ProgrammeEntry.MovementHistory]] {
        let wanted = Dictionary(grouping: exercises, by: \.key).mapValues { Set($0.map(\.mode)) }
        var here = Set<UUID>()
        if let day {
            var logged = FetchDescriptor<LoggedDay>(predicate: #Predicate { $0.planID == day })
            logged.propertiesToFetch = [\.sessionID]
            here = Set(try context.fetch(logged).map(\.sessionID))
        }
        var result: [String: [ExerciseMetric: ProgrammeEntry.MovementHistory]] = [:]
        for (key, modes) in wanted {
            let history = try load(key, modes: modes, limit: limit, excluding: current, here: here, in: context)
            if !history.isEmpty { result[key] = history }
        }
        return result
    }

    private static func load(_ key: String, modes: Set<ExerciseMetric>, limit: Int?, excluding current: UUID?,
                             here: Set<UUID>, in context: ModelContext)
        throws -> [ExerciseMetric: ProgrammeEntry.MovementHistory] {
        var descriptor = FetchDescriptor<IndexedWorkoutSet>(
            predicate: #Predicate { $0.exerciseKey == key && $0.isDeload == false && $0.setID != nil },
            sortBy: [SortDescriptor(\IndexedWorkoutSet.startedAt, order: .reverse),
                     SortDescriptor(\IndexedWorkoutSet.movementPosition),
                     SortDescriptor(\IndexedWorkoutSet.position)])
        descriptor.propertiesToFetch = [\.sessionID, \.startedAt, \.movementPosition, \.position, \.setID, \.kind,
                                        \.mode, \.kilograms, \.reps, \.rir, \.programmeSetIndex, \.completedAt]
        if let limit { descriptor.fetchLimit = limit }
        let rows = try context.fetch(descriptor)

        let working = SetKind.working.rawValue
        let failure = SetKind.failure.rawValue
        var lastRow: [ExerciseMetric: [Int: IndexedWorkoutSet]] = [:]
        var best: [ExerciseMetric: [Int: [Double: Int]]] = [:]
        var lastAtLoad: [ExerciseMetric: [Int: [Double: IndexedWorkoutSet]]] = [:]
        var previous: [ExerciseMetric: [LoggedSet]] = [:]
        // The same for workouts of the day being logged.
        var lastRowHere: [ExerciseMetric: [Int: IndexedWorkoutSet]] = [:]
        var lastAtLoadHere: [ExerciseMetric: [Int: [Double: IndexedWorkoutSet]]] = [:]
        var previousHere: [ExerciseMetric: [LoggedSet]] = [:]
        var sessionSets: [ExerciseMetric: [LoggedSet]] = [:]
        var index = 0
        // Rows arrive newest workout first, then by exercise and set position, so each
        // workout and each exercise within it is one contiguous run.
        while index < rows.count {
            let session = rows[index].sessionID
            if session == current {
                index += 1
                continue
            }
            sessionSets.removeAll(keepingCapacity: true)
            let isHere = here.contains(session)
            while index < rows.count && rows[index].sessionID == session {
                let movement = rows[index].movementPosition
                let movementMode = rows[index].metric
                let compares = modes.contains(movementMode)
                var fallback = 0
                while index < rows.count && rows[index].sessionID == session && rows[index].movementPosition == movement {
                    let row = rows[index]
                    index += 1
                    let metric = row.metric
                    let valid = row.completedAt != nil && row.canComplete
                    let unseen = previous[metric] == nil || (isHere && previousHere[metric] == nil)
                    if valid && unseen && modes.contains(metric) {
                        sessionSets[metric, default: []].append(row.loggedSet)
                    }
                    guard row.kind == working || row.kind == failure else { continue }
                    let slot = row.programmeSetIndex ?? fallback
                    fallback += 1
                    guard compares, metric == movementMode, valid, let reps = row.reps else { continue }
                    let done = row.completedAt ?? .distantPast
                    if lastRow[metric]?[slot].map({ done > ($0.completedAt ?? .distantPast) }) ?? true {
                        lastRow[metric, default: [:]][slot] = row
                    }
                    if isHere, lastRowHere[metric]?[slot].map({ done > ($0.completedAt ?? .distantPast) }) ?? true {
                        lastRowHere[metric, default: [:]][slot] = row
                    }
                    let load = metric.usesLoad ? (row.kilograms ?? 0) : 0
                    if lastAtLoad[metric]?[slot]?[load].map({ done > ($0.completedAt ?? .distantPast) }) ?? true {
                        lastAtLoad[metric, default: [:]][slot, default: [:]][load] = row
                    }
                    if isHere, lastAtLoadHere[metric]?[slot]?[load].map({ done > ($0.completedAt ?? .distantPast) }) ?? true {
                        lastAtLoadHere[metric, default: [:]][slot, default: [:]][load] = row
                    }
                    if reps > (best[metric]?[slot]?[load] ?? 0) {
                        best[metric, default: [:]][slot, default: [:]][load] = reps
                    }
                }
            }
            for (metric, sets) in sessionSets {
                if previous[metric] == nil { previous[metric] = sets }
                if isHere && previousHere[metric] == nil { previousHere[metric] = sets }
            }
        }

        var history: [ExerciseMetric: ProgrammeEntry.MovementHistory] = [:]
        for (metric, slots) in lastRow.merging(lastRowHere, uniquingKeysWith: { _, here in here }) {
            for (slot, row) in slots {
                history[metric, default: ProgrammeEntry.MovementHistory()].comparisons.last[slot] = row.loggedSet
            }
        }
        for (metric, slots) in best {
            history[metric, default: ProgrammeEntry.MovementHistory()].comparisons.bestAtLoad = slots
        }
        // The day's own come second, so they replace those from other days.
        for source in [lastAtLoad, lastAtLoadHere] {
            for (metric, slots) in source {
                for (slot, loads) in slots {
                    for (load, row) in loads {
                        history[metric, default: ProgrammeEntry.MovementHistory()].comparisons.lastAtLoad[slot, default: [:]][load] = row.reps
                    }
                }
            }
        }
        for (metric, sets) in previous.merging(previousHere, uniquingKeysWith: { _, here in here }) {
            history[metric, default: ProgrammeEntry.MovementHistory()].previous = sets
        }
        return history
    }
}
