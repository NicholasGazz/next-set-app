import Foundation
import SwiftData

/// v9 adds one row per workout and program day. Home reads each day's newest row instead of
/// opening workouts until it has found them all. Like the set table, the rows are a copy of the
/// workouts and can be rebuilt from them at any time.
enum TrainingSchemaV9: VersionedSchema {
    static var versionIdentifier = Schema.Version(9, 0, 0)
    static var models: [any PersistentModel.Type] {
        TrainingSchemaV8.models + [LoggedDay.self]
    }
}

/// A program day that was logged in one workout.
@Model final class LoggedDay {
    #Index<LoggedDay>([\.planID, \.startedAt], [\.sessionID])

    var sessionID: UUID
    var planID: UUID
    var startedAt: Date
    /// The best set to show on Home, for example "Bench Press 100 kg × 6".
    var topSet: String?

    init(sessionID: UUID, planID: UUID, startedAt: Date, topSet: String?) {
        self.sessionID = sessionID
        self.planID = planID
        self.startedAt = startedAt
        self.topSet = topSet
    }
}

enum DayLog {
    /// Each program day in a workout, with its best set.
    static func days(_ movements: [WorkoutExercise]) -> [UUID: String?] {
        var days: [UUID: String?] = [:]
        for id in Set(movements.compactMap(\.sourcePlanID)) {
            days.updateValue(HomeSummary.topSet(movements.filter { $0.sourcePlanID == id }), forKey: id)
        }
        return days
    }

    static func write(_ session: WorkoutSession, movements: [WorkoutExercise], in context: ModelContext,
                      isNew: Bool) throws {
        if !isNew { try delete(session.id, in: context) }
        for (planID, topSet) in days(movements) {
            context.insert(LoggedDay(sessionID: session.id, planID: planID, startedAt: session.startedAt, topSet: topSet))
        }
    }

    static func delete(_ id: UUID, in context: ModelContext) throws {
        let rows = try context.fetch(FetchDescriptor<LoggedDay>(predicate: #Predicate { $0.sessionID == id }))
        for row in rows { context.delete(row) }
    }

    /// The last time a program day was logged. One indexed read, also when it never was.
    static func latest(_ planID: UUID, in context: ModelContext) throws -> LoggedDay? {
        var request = FetchDescriptor<LoggedDay>(predicate: #Predicate { $0.planID == planID },
                                                 sortBy: [SortDescriptor(\LoggedDay.startedAt, order: .reverse)])
        request.fetchLimit = 1
        return try context.fetch(request).first
    }

    /// Adds rows for finished workouts that have none yet, in batches that are each saved, so an
    /// interrupted first launch carries on where it stopped.
    static func backfill(_ container: ModelContainer, batchSize: Int = 100) throws {
        let reader = ModelContext(container)
        var known = FetchDescriptor<LoggedDay>()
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

    /// Compares the rows with the workouts. An empty result means they match.
    static func mismatches(in context: ModelContext) throws -> [String] {
        var balance: [String: Int] = [:]
        let finished = try context.fetch(FetchDescriptor<WorkoutSession>(predicate: #Predicate { $0.finishedAt != nil }))
        for session in finished {
            for (planID, topSet) in days(try session.exercises()) {
                balance[describe(session.id, planID, session.startedAt, topSet), default: 0] += 1
            }
        }
        for row in try context.fetch(FetchDescriptor<LoggedDay>()) {
            balance[describe(row.sessionID, row.planID, row.startedAt, row.topSet), default: 0] -= 1
        }
        return balance.filter { $0.value != 0 }.map { line, count in
            count > 0 ? "Logged day missing: \(line)" : "Logged day not in any workout: \(line)"
        }.sorted()
    }

    private static func describe(_ session: UUID, _ plan: UUID, _ start: Date, _ topSet: String?) -> String {
        [session.uuidString, plan.uuidString, String(start.timeIntervalSinceReferenceDate), topSet ?? "-"]
            .joined(separator: " | ")
    }
}
