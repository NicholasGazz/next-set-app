import SwiftData
import Foundation

/// v7 adds a set table beside the workouts. Workouts stay the source of truth: every
/// row here is a copy that can be rebuilt from them at any time.
/// Build 2 shipped v7: never change the models it lists.
enum TrainingSchemaV7: VersionedSchema {
    static var versionIdentifier = Schema.Version(7, 0, 0)
    static var models: [any PersistentModel.Type] {
        TrainingSchemaV6.models + [IndexedExercise.self, IndexedSession.self, IndexedWorkoutSet.self]
    }
}

/// Every exercise that appears in the set table, with the name it was first logged under.
@Model final class IndexedExercise {
    @Attribute(.unique) var key: String
    var name: String

    init(key: String, name: String) {
        self.key = key
        self.name = name
    }
}

/// Every finished workout that is in the set table.
@Model final class IndexedSession {
    @Attribute(.unique) var id: UUID
    var startedAt: Date
    var finishedAt: Date?

    init(_ source: WorkoutSession) {
        id = source.id
        startedAt = source.startedAt
        finishedAt = source.finishedAt
    }
}

/// One row per logged set. A movement with a note but no sets gets one row with no set.
/// Rows hold the workout ID and exercise key instead of relationships: a to-many list
/// on the exercise would grow to every set ever logged and slow every insert.
@Model final class IndexedWorkoutSet {
    // Editing or deleting a workout finds its rows by workout ID. Charts and records
    // find one exercise's counted sets in a date range.
    #Index<IndexedWorkoutSet>([\.sessionID], [\.exerciseKey, \.mode, \.counted, \.startedAt])

    var sessionID: UUID
    var exerciseKey: String
    var startedAt: Date
    var movementPosition: Int
    var position: Int
    var notes: String
    var setID: UUID?
    var kind: String?
    var mode: String
    var kilograms: Double?
    var reps: Int?
    var rir: Int?
    var programmeSetIndex: Int?
    var completedAt: Date?
    var isDeload: Bool
    /// Completed, valid and not a warm-up: the sets that Stats and records count.
    var counted: Bool
    var summary: String

    init(session: WorkoutSession, exerciseKey: String, movement: WorkoutExercise,
         movementPosition: Int, position: Int, notes: String, set: LoggedSet?) {
        sessionID = session.id
        self.exerciseKey = exerciseKey
        startedAt = session.startedAt
        self.movementPosition = movementPosition
        self.position = position
        self.notes = notes
        setID = set?.id
        kind = set?.kind.rawValue
        mode = (set?.mode ?? movement.mode).rawValue
        kilograms = set?.kilograms
        reps = set.flatMap { Int($0.reps) }
        rir = set?.rir
        programmeSetIndex = set?.programmeSetIndex
        completedAt = set?.completedAt
        isDeload = movement.isDeload == true
        counted = set.map { $0.completedAt != nil && $0.canComplete && $0.kind != .warmUp } ?? false
        summary = set?.summary ?? ""
    }

    var metric: ExerciseMetric { ExerciseMetric(rawValue: mode) ?? .load }

    /// Matches `LoggedSet.canComplete` for the stored values.
    var canComplete: Bool {
        setID != nil && (!metric.usesLoad || kilograms != nil) && (reps ?? 0) > 0
    }

    /// Enough of the original set for the chart, record and suggestion maths.
    var loggedSet: LoggedSet {
        var copy = LoggedSet()
        if let setID { copy.id = setID }
        copy.weight = kilograms?.kilogramText ?? ""
        copy.reps = reps.map { String($0) } ?? ""
        copy.kind = kind.flatMap { SetKind(rawValue: $0) } ?? .working
        copy.completedAt = completedAt
        copy.programmeSetIndex = programmeSetIndex
        copy.metric = metric
        copy.rir = rir
        return copy
    }
}

extension Double {
    /// "80" for whole numbers, otherwise up to three decimals with a full stop.
    var kilogramText: String {
        if isFinite, self == rounded(), abs(self) < 1e12 { return String(Int(self)) }
        var text = String(format: "%.3f", self)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text
    }
}

enum WorkoutSetIndex {
    /// Brings one workout's set rows and summary rows up to date. Unfinished workouts have none.
    static func update(_ source: WorkoutSession, in context: ModelContext) throws {
        var exercises = Set<String>()
        try update(source, in: context, exercises: &exercises)
    }

    /// `isNew` skips looking for existing rows, for workouts known not to be indexed yet.
    /// `exercises` remembers which exercise keys are already registered in this context.
    /// `includeSummaries` and `includeDays` are false only for tests that build a v7 or v8 store.
    static func update(_ source: WorkoutSession, in context: ModelContext,
                       exercises: inout Set<String>, isNew: Bool = false,
                       includeSummaries: Bool = true, includeDays: Bool = true) throws {
        guard source.finishedAt != nil else { return try remove(source.id, in: context) }
        let id = source.id
        var session: IndexedSession?
        if !isNew {
            var request = FetchDescriptor<IndexedSession>(predicate: #Predicate { $0.id == id })
            request.fetchLimit = 1
            session = try context.fetch(request).first
            if session != nil { try deleteRows(of: id, in: context) }
        }
        if let session {
            session.startedAt = source.startedAt
            session.finishedAt = source.finishedAt
        } else {
            context.insert(IndexedSession(source))
        }
        let movements = try source.exercises()
        for (i, movement) in movements.enumerated() {
            let key = movement.key
            try register(key, name: movement.name, known: &exercises, in: context)
            // A movement can have a note even if all its sets were removed.
            if movement.sets.isEmpty {
                context.insert(IndexedWorkoutSet(session: source, exerciseKey: key, movement: movement,
                                                 movementPosition: i, position: 0, notes: movement.notes, set: nil))
            }
            for (position, set) in movement.sets.enumerated() {
                context.insert(IndexedWorkoutSet(session: source, exerciseKey: key, movement: movement,
                                                 movementPosition: i, position: position,
                                                 notes: position == 0 ? movement.notes : "", set: set))
            }
        }
        if includeSummaries {
            try SummaryTable.write(source, movements: movements, in: context, isNew: isNew)
        }
        if includeDays { try DayLog.write(source, movements: movements, in: context, isNew: isNew) }
    }

    /// Removes a workout's rows, for example when the workout is deleted.
    static func remove(_ id: UUID, in context: ModelContext) throws {
        try deleteRows(of: id, in: context)
        try SummaryTable.delete(id, in: context)
        try DayLog.delete(id, in: context)
        var request = FetchDescriptor<IndexedSession>(predicate: #Predicate { $0.id == id })
        request.fetchLimit = 1
        if let session = try context.fetch(request).first { context.delete(session) }
    }

    private static func deleteRows(of id: UUID, in context: ModelContext) throws {
        let rows = try context.fetch(FetchDescriptor<IndexedWorkoutSet>(predicate: #Predicate { $0.sessionID == id }))
        for row in rows { context.delete(row) }
    }

    private static func register(_ key: String, name: String, known: inout Set<String>,
                                 in context: ModelContext) throws {
        guard !known.contains(key) else { return }
        var request = FetchDescriptor<IndexedExercise>(predicate: #Predicate { $0.key == key })
        request.fetchLimit = 1
        if try context.fetchCount(request) == 0 { context.insert(IndexedExercise(key: key, name: name)) }
        known.insert(key)
    }

    /// Indexes every finished workout that isn't in the set table yet. Each batch is saved
    /// on its own, so an interrupted first launch carries on where it stopped.
    static func backfill(_ container: ModelContainer, batchSize: Int = 100) throws {
        let reader = ModelContext(container)
        let indexed = Set(try reader.fetch(FetchDescriptor<IndexedSession>()).map(\.id))
        var descriptor = FetchDescriptor<WorkoutSession>(predicate: #Predicate { $0.finishedAt != nil },
                                                         sortBy: [SortDescriptor(\WorkoutSession.startedAt)])
        descriptor.propertiesToFetch = [\.id]
        let pending = try reader.fetch(descriptor).map(\.id).filter { !indexed.contains($0) }
        var exercises = Set<String>()
        var start = 0
        while start < pending.count {
            let chunk = Array(pending[start..<min(start + batchSize, pending.count)])
            start += batchSize
            try autoreleasepool {
                let context = ModelContext(container)
                context.autosaveEnabled = false
                let sessions = try context.fetch(FetchDescriptor<WorkoutSession>(
                    predicate: #Predicate<WorkoutSession> { chunk.contains($0.id) }))
                for session in sessions { try update(session, in: context, exercises: &exercises, isNew: true) }
                try context.save()
            }
        }
    }

    /// Clears the set table and summaries and builds them again from the saved workouts.
    /// Workouts aren't changed.
    static func rebuild(_ container: ModelContainer) throws {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        try context.delete(model: IndexedWorkoutSet.self)
        try context.delete(model: IndexedSession.self)
        try context.delete(model: IndexedExercise.self)
        try context.delete(model: ExerciseSummary.self)
        try context.delete(model: LoggedDay.self)
        try context.save()
        try backfill(container)
        try SummaryTable.backfill(container)
        try DayLog.backfill(container)
    }

    /// Compares the set table and summaries with the workouts they were built from.
    /// An empty result means they match.
    static func mismatches(in context: ModelContext, limit: Int = 20) throws -> [String] {
        var balance: [String: Int] = [:]
        var expectedSessions: [UUID: Date] = [:]
        var expectedKeys = Set<String>()
        let finished = try context.fetch(FetchDescriptor<WorkoutSession>(predicate: #Predicate { $0.finishedAt != nil }))
        for session in finished {
            expectedSessions[session.id] = session.startedAt
            for (i, movement) in try session.exercises().enumerated() {
                expectedKeys.insert(movement.key)
                let sets: [LoggedSet?] = movement.sets.isEmpty ? [nil] : movement.sets.map { Optional($0) }
                for (position, set) in sets.enumerated() {
                    let line = describe(session: session.id, start: session.startedAt, key: movement.key,
                                        movement: i, position: position, setID: set?.id,
                                        mode: (set?.mode ?? movement.mode).rawValue, kg: set?.kilograms,
                                        reps: set.flatMap { Int($0.reps) }, kind: set?.kind.rawValue,
                                        completed: set?.completedAt, deload: movement.isDeload == true)
                    balance[line, default: 0] += 1
                }
            }
        }
        var problems: [String] = []
        for row in try context.fetch(FetchDescriptor<IndexedWorkoutSet>()) {
            let line = describe(session: row.sessionID, start: row.startedAt, key: row.exerciseKey,
                                movement: row.movementPosition, position: row.position, setID: row.setID,
                                mode: row.mode, kg: row.kilograms, reps: row.reps, kind: row.kind,
                                completed: row.completedAt, deload: row.isDeload)
            balance[line, default: 0] -= 1
        }
        for (line, count) in balance where count != 0 {
            problems.append(count > 0 ? "Missing from set table: \(line)" : "Not in any workout: \(line)")
        }
        var indexedSessions: [UUID: Date] = [:]
        for session in try context.fetch(FetchDescriptor<IndexedSession>()) { indexedSessions[session.id] = session.startedAt }
        if indexedSessions != expectedSessions {
            problems.append("Set table lists \(indexedSessions.count) workouts, expected \(expectedSessions.count) with matching dates")
        }
        let keys = Set(try context.fetch(FetchDescriptor<IndexedExercise>()).map(\.key))
        for key in expectedKeys.subtracting(keys) { problems.append("Exercise not registered: \(key)") }
        problems += try SummaryTable.mismatches(in: context)
        problems += try DayLog.mismatches(in: context)
        return Array(problems.sorted().prefix(limit))
    }

    private static func describe(session: UUID, start: Date, key: String, movement: Int, position: Int,
                                 setID: UUID?, mode: String, kg: Double?, reps: Int?, kind: String?,
                                 completed: Date?, deload: Bool) -> String {
        var parts: [String] = []
        parts.append(session.uuidString)
        parts.append(String(start.timeIntervalSinceReferenceDate))
        parts.append(key)
        parts.append("movement \(movement) set \(position)")
        parts.append(setID?.uuidString ?? "note only")
        parts.append(mode)
        parts.append(kg.map { String($0) } ?? "-")
        parts.append(reps.map { String($0) } ?? "-")
        parts.append(kind ?? "-")
        parts.append(completed.map { String($0.timeIntervalSinceReferenceDate) } ?? "-")
        parts.append(deload ? "deload" : "regular")
        return parts.joined(separator: " | ")
    }
}

/// Reads for screens. Each call fetches only the rows it needs instead of decoding workouts.
enum SetTable {
    /// Sets that count for Stats and records, oldest first, in logged order within a workout.
    static func countedSets(_ key: String, mode: ExerciseMetric, since: Date = .distantPast,
                            in context: ModelContext) throws -> [IndexedWorkoutSet] {
        let raw = mode.rawValue
        var descriptor = FetchDescriptor<IndexedWorkoutSet>(
            predicate: #Predicate { $0.exerciseKey == key && $0.mode == raw && $0.counted == true && $0.startedAt >= since },
            sortBy: [SortDescriptor(\IndexedWorkoutSet.startedAt), SortDescriptor(\IndexedWorkoutSet.movementPosition),
                     SortDescriptor(\IndexedWorkoutSet.position)])
        // Only the columns the chart maths reads; notes and summaries stay on disk.
        descriptor.propertiesToFetch = [\.sessionID, \.startedAt, \.setID, \.kind, \.mode, \.kilograms, \.reps,
                                        \.rir, \.programmeSetIndex, \.completedAt]
        return try context.fetch(descriptor)
    }

    /// The same points as `StrengthPoint.history`, read from the set table.
    static func strengthHistory(_ key: String, mode: ExerciseMetric, since: Date = .distantPast,
                                in context: ModelContext) throws -> [StrengthPoint] {
        var points: [StrengthPoint] = []
        var current: (id: UUID, date: Date, sets: [LoggedSet])?
        for row in try countedSets(key, mode: mode, since: since, in: context) {
            if current?.id != row.sessionID {
                if let done = current { points.append(StrengthPoint(id: done.id, date: done.date, sets: done.sets)) }
                current = (row.sessionID, row.startedAt, [])
            }
            current?.sets.append(row.loggedSet)
        }
        if let done = current { points.append(StrengthPoint(id: done.id, date: done.date, sets: done.sets)) }
        return points
    }
}
