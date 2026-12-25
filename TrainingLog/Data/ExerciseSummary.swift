import Foundation
import SwiftData

/// v8 adds one summary row per workout, exercise and tracking mode. Lifetime charts, records
/// and muscle totals read these small rows instead of every set. Like the set table, the rows
/// are a copy of the workouts and can be rebuilt from them at any time.
enum TrainingSchemaV8: VersionedSchema {
    static var versionIdentifier = Schema.Version(8, 0, 0)
    static var models: [any PersistentModel.Type] {
        TrainingSchemaV7.models + [ExerciseSummary.self]
    }
}

/// The numbers Stats needs from one workout's counted sets of one exercise in one tracking mode.
/// Uses the same maths as `StrengthPoint`.
struct SummaryValues: Equatable {
    var topKilograms: Double?
    var lightestKilograms: Double?
    var maxReps: Int?
    var volume: Double
    var estimatedMax: Double?
    var brzyckiMax: Double?
    var heaviestSingle: Double?
    var setCount: Int

    init(sets: [LoggedSet]) {
        let point = StrengthPoint(id: UUID(), date: .distantPast, sets: sets)
        let loads = sets.compactMap(\.kilograms)
        topKilograms = loads.max()
        lightestKilograms = loads.min()
        maxReps = sets.compactMap { Int($0.reps) }.max()
        volume = point.volume
        estimatedMax = point.estimatedMax
        brzyckiMax = point.brzyckiMax
        heaviestSingle = sets.filter { Int($0.reps) == 1 }.compactMap(\.kilograms).max()
        setCount = sets.count
    }
}

@Model final class ExerciseSummary {
    #Index<ExerciseSummary>([\.sessionID], [\.exerciseKey, \.mode, \.startedAt], [\.startedAt])

    var sessionID: UUID
    var exerciseKey: String
    var mode: String
    var startedAt: Date
    var topKilograms: Double?
    var lightestKilograms: Double?
    var maxReps: Int?
    var volume: Double
    /// Epley estimate.
    var estimatedMax: Double?
    var brzyckiMax: Double?
    var heaviestSingle: Double?
    var setCount: Int

    init(sessionID: UUID, startedAt: Date, key: String, mode: ExerciseMetric, values: SummaryValues) {
        self.sessionID = sessionID
        self.startedAt = startedAt
        exerciseKey = key
        self.mode = mode.rawValue
        topKilograms = values.topKilograms
        lightestKilograms = values.lightestKilograms
        maxReps = values.maxReps
        volume = values.volume
        estimatedMax = values.estimatedMax
        brzyckiMax = values.brzyckiMax
        heaviestSingle = values.heaviestSingle
        setCount = values.setCount
    }

    var metric: ExerciseMetric { ExerciseMetric(rawValue: mode) ?? .load }
    /// The same as `StrengthPoint.weight`: the heaviest load, or 0 when there is none.
    var weight: Double { topKilograms ?? 0 }
    /// The same as `StrengthPoint.reps`.
    var reps: Double { Double(maxReps ?? 0) }
}

/// Counted sets of one exercise in one tracking mode within a workout.
struct SummaryGroup {
    let key: String
    let mode: ExerciseMetric
    var sets: [LoggedSet]
}

enum SummaryTable {
    /// Groups completed, valid, non-warm-up sets by exercise key and each set's own mode,
    /// across every movement of that exercise in the workout, as `StrengthPoint.history` does.
    static func groups(_ movements: [WorkoutExercise]) -> [SummaryGroup] {
        var groups: [SummaryGroup] = []
        var index: [String: Int] = [:]
        for movement in movements {
            let key = movement.key
            for set in movement.sets where set.completedAt != nil && set.kind != .warmUp && set.canComplete {
                let id = key + "\u{1F}" + set.mode.rawValue
                if let i = index[id] {
                    groups[i].sets.append(set)
                } else {
                    index[id] = groups.count
                    groups.append(SummaryGroup(key: key, mode: set.mode, sets: [set]))
                }
            }
        }
        return groups
    }

    static func write(_ session: WorkoutSession, movements: [WorkoutExercise], in context: ModelContext,
                      isNew: Bool) throws {
        if !isNew { try delete(session.id, in: context) }
        for group in groups(movements) {
            context.insert(ExerciseSummary(sessionID: session.id, startedAt: session.startedAt, key: group.key,
                                           mode: group.mode, values: SummaryValues(sets: group.sets)))
        }
    }

    static func delete(_ id: UUID, in context: ModelContext) throws {
        let rows = try context.fetch(FetchDescriptor<ExerciseSummary>(predicate: #Predicate { $0.sessionID == id }))
        for row in rows { context.delete(row) }
    }

    /// Summarises finished workouts that have no summary rows yet, in batches that are each saved,
    /// so an interrupted first launch carries on where it stopped.
    static func backfill(_ container: ModelContainer, batchSize: Int = 100) throws {
        let reader = ModelContext(container)
        var known = FetchDescriptor<ExerciseSummary>()
        known.propertiesToFetch = [\.sessionID]
        let done = Set(try reader.fetch(known).map(\.sessionID))
        var descriptor = FetchDescriptor<WorkoutSession>(predicate: #Predicate { $0.finishedAt != nil },
                                                         sortBy: [SortDescriptor(\WorkoutSession.startedAt)])
        descriptor.propertiesToFetch = [\.id]
        let pending = try reader.fetch(descriptor).map(\.id).filter { !done.contains($0) }
        var start = 0
        while start < pending.count {
            let chunk = Array(pending[start..<min(start + batchSize, pending.count)])
            start += batchSize
            try autoreleasepool {
                let context = ModelContext(container)
                context.autosaveEnabled = false
                let sessions = try context.fetch(FetchDescriptor<WorkoutSession>(
                    predicate: #Predicate<WorkoutSession> { chunk.contains($0.id) }))
                for session in sessions {
                    try write(session, movements: try session.exercises(), in: context, isNew: true)
                }
                try context.save()
            }
        }
    }

    /// One exercise's summaries, oldest first. With no mode, every tracking mode is returned.
    static func rows(_ key: String, mode: ExerciseMetric? = nil, since: Date = .distantPast,
                     in context: ModelContext) throws -> [ExerciseSummary] {
        if let mode {
            let raw = mode.rawValue
            return try context.fetch(FetchDescriptor<ExerciseSummary>(
                predicate: #Predicate { $0.exerciseKey == key && $0.mode == raw && $0.startedAt >= since },
                sortBy: [SortDescriptor(\ExerciseSummary.startedAt)]))
        }
        return try context.fetch(FetchDescriptor<ExerciseSummary>(
            predicate: #Predicate { $0.exerciseKey == key && $0.startedAt >= since },
            sortBy: [SortDescriptor(\ExerciseSummary.startedAt)]))
    }

    /// When an exercise was last done in one tracking mode.
    static func latest(_ key: String, mode: ExerciseMetric, in context: ModelContext) throws -> Date? {
        let raw = mode.rawValue
        var request = FetchDescriptor<ExerciseSummary>(predicate: #Predicate { $0.exerciseKey == key && $0.mode == raw },
                                                       sortBy: [SortDescriptor(\ExerciseSummary.startedAt, order: .reverse)])
        request.fetchLimit = 1
        return try context.fetch(request).first?.startedAt
    }

    /// Every summary in a date range, for weekly muscle totals.
    static func rows(in interval: DateInterval, context: ModelContext) throws -> [ExerciseSummary] {
        let start = interval.start, end = interval.end
        return try context.fetch(FetchDescriptor<ExerciseSummary>(
            predicate: #Predicate { $0.startedAt >= start && $0.startedAt < end },
            sortBy: [SortDescriptor(\ExerciseSummary.startedAt)]))
    }

    /// Compares the summary rows with the workouts. An empty result means they match.
    static func mismatches(in context: ModelContext) throws -> [String] {
        var balance: [String: Int] = [:]
        let finished = try context.fetch(FetchDescriptor<WorkoutSession>(predicate: #Predicate { $0.finishedAt != nil }))
        for session in finished {
            for group in groups(try session.exercises()) {
                let line = describe(session.id, session.startedAt, group.key, group.mode.rawValue, SummaryValues(sets: group.sets))
                balance[line, default: 0] += 1
            }
        }
        for row in try context.fetch(FetchDescriptor<ExerciseSummary>()) {
            var values = SummaryValues(sets: [])
            values.topKilograms = row.topKilograms
            values.lightestKilograms = row.lightestKilograms
            values.maxReps = row.maxReps
            values.volume = row.volume
            values.estimatedMax = row.estimatedMax
            values.brzyckiMax = row.brzyckiMax
            values.heaviestSingle = row.heaviestSingle
            values.setCount = row.setCount
            balance[describe(row.sessionID, row.startedAt, row.exerciseKey, row.mode, values), default: 0] -= 1
        }
        return balance.filter { $0.value != 0 }.map { line, count in
            count > 0 ? "Summary missing: \(line)" : "Summary not in any workout: \(line)"
        }.sorted()
    }

    private static func describe(_ session: UUID, _ start: Date, _ key: String, _ mode: String,
                                 _ values: SummaryValues) -> String {
        func text(_ value: Double?) -> String { value.map { String($0) } ?? "-" }
        return [session.uuidString, String(start.timeIntervalSinceReferenceDate), key, mode,
                text(values.topKilograms), text(values.lightestKilograms), values.maxReps.map { String($0) } ?? "-",
                String(values.volume), text(values.estimatedMax), text(values.brzyckiMax), text(values.heaviestSingle),
                String(values.setCount)].joined(separator: " | ")
    }
}
