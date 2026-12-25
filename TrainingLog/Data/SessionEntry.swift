import Foundation
import SwiftData

/// What one of a program day's exercises already has saved in a workout.
struct SavedExercise {
    /// Sets by their row on the logging screen. A row can hold more than one.
    var sets: [Int: [LoggedSet]] = [:]
    var notes: [String] = []

    mutating func add(note: String) {
        if !note.isEmpty && !notes.contains(note) { notes.append(note) }
    }

    /// Takes the sets that were just saved out of the entry fields. Their rows are left blank at the
    /// same weight, ready for another set, and the note goes back to the plan's. Rows that haven't
    /// been reached yet keep everything typed in them.
    mutating func take(from entry: inout WorkoutExercise, planNote: String) {
        var moved = false
        for row in entry.sets.indices where !entry.sets[row].reps.isEmpty {
            let set = entry.sets[row]
            sets[row, default: []].append(set)
            entry.sets[row] = LoggedSet(weight: set.weight, metric: set.metric)
            moved = true
        }
        guard moved else { return }
        if entry.notes != planNote { add(note: entry.notes) }
        entry.notes = planNote
    }
}

enum SessionEntry {
    static func latest(for planID: UUID, on date: Date, in context: ModelContext,
                       calendar: Calendar = .current) throws -> WorkoutSession? {
        guard let day = calendar.dateInterval(of: .day, for: date) else { return nil }
        let start = day.start, end = day.end
        let request = FetchDescriptor<WorkoutSession>(
            predicate: #Predicate { $0.startedAt >= start && $0.startedAt < end },
            sortBy: [SortDescriptor(\WorkoutSession.startedAt, order: .reverse)])
        for row in try context.fetch(request) where row.finishedAt != nil {
            if try row.exercises().contains(where: { $0.sourcePlanID == planID }) { return row }
        }
        return nil
    }

    static func find(_ id: UUID, in context: ModelContext) throws -> WorkoutSession? {
        var request = FetchDescriptor<WorkoutSession>(predicate: #Predicate { $0.id == id })
        request.fetchLimit = 1
        return try context.fetch(request).first
    }

    /// The sets saved from a program day in this workout, by the plan's exercise ID.
    static func saved(in session: WorkoutSession, planID: UUID) throws -> [UUID: SavedExercise] {
        var result: [UUID: SavedExercise] = [:]
        for movement in try session.exercises() where movement.sourcePlanID == planID {
            guard let id = movement.sourceMovementID else { continue }
            var exercise = result[id] ?? SavedExercise()
            exercise.add(note: movement.notes)
            for (position, set) in movement.sets.enumerated() where set.completedAt != nil {
                exercise.sets[set.programmeSetIndex ?? position, default: []].append(set)
            }
            result[id] = exercise
        }
        return result
    }

    /// Each exercise's working sets from the last workout that logged it on this program day, by row.
    /// The same exercise on another day isn't counted, so A and B days keep their own weights.
    /// Reads recent workouts, newest first, and stops once every exercise has been found.
    static func lastLogged(_ exercises: [UUID: ExerciseMetric], planID: UUID, excluding current: UUID,
                           in context: ModelContext, limit: Int = 60) throws -> [UUID: [Int: LoggedSet]] {
        guard !exercises.isEmpty else { return [:] }
        var request = FetchDescriptor<WorkoutSession>(
            predicate: #Predicate { $0.finishedAt != nil },
            sortBy: [SortDescriptor(\WorkoutSession.startedAt, order: .reverse)])
        request.fetchLimit = limit
        var result: [UUID: [Int: LoggedSet]] = [:]
        for session in try context.fetch(request) where session.id != current {
            // One unreadable workout shouldn't stop the day from opening.
            let movements = (try? saved(in: session, planID: planID)) ?? [:]
            for (id, movement) in movements where result[id] == nil {
                guard let mode = exercises[id] else { continue }
                var sets: [Int: LoggedSet] = [:]
                for (row, logged) in movement.sets {
                    sets[row] = logged.last(where: { $0.kind.isWorking && $0.mode == mode && $0.canComplete })
                }
                if !sets.isEmpty { result[id] = sets }
            }
            if result.count == exercises.count { break }
        }
        return result
    }

    /// Adds ticked sets to a workout, in row order within each exercise. Used by the logging screen
    /// that saves each set. An exercise keeps one note for the workout.
    static func add(_ sets: [(movement: WorkoutExercise, set: LoggedSet)], plan: TrainingPlan, sessionID: UUID,
                    startedAt: Date, now: Date, in context: ModelContext) throws -> WorkoutSession {
        let existing = try find(sessionID, in: context)
        let row = existing ?? WorkoutSession()
        var movements = try row.exercises()
        var seen = Set(movements.flatMap { $0.sets.map(\.id) })
        var changed = false
        for (movement, value) in sets where value.canComplete && seen.insert(value.id).inserted {
            changed = true
            var set = value
            set.completedAt = now
            if let i = movements.lastIndex(where: {
                $0.sourceMovementID == movement.sourceMovementID && $0.key == movement.key && $0.mode == movement.mode
            }) {
                let slot = set.programmeSetIndex ?? movements[i].sets.count
                let place = movements[i].sets.firstIndex { ($0.programmeSetIndex ?? 0) > slot } ?? movements[i].sets.count
                movements[i].sets.insert(set, at: place)
                movements[i].notes = movement.notes
            } else {
                var first = movement
                first.id = UUID()
                first.sets = [set]
                movements.append(first)
            }
        }
        if changed {
            if existing == nil {
                row.id = sessionID
                row.notes = plan.title
                row.startedAt = min(startedAt, now)
                context.insert(row)
            }
            row.finishedAt = max(now, row.finishedAt ?? row.startedAt)
            try row.replaceExercises(movements)
        }
        return row
    }

    static func append(_ entries: [WorkoutExercise], plan: TrainingPlan, sessionID: UUID,
                       startedAt: Date, now: Date, in context: ModelContext) throws -> WorkoutSession {
        let existing = try find(sessionID, in: context)
        let row = existing ?? WorkoutSession()
        var movements = try row.exercises()
        var seen = Set(movements.flatMap { $0.sets.map(\.id) })
        var changed = false
        for var movement in ProgrammeEntry.completed(entries, at: now) {
            movement.sets = movement.sets.filter { seen.insert($0.id).inserted }
            guard !movement.sets.isEmpty else { continue }
            changed = true
            if let id = movement.sourceMovementID,
               let i = movements.firstIndex(where: { $0.sourceMovementID == id && $0.mode == movement.mode && $0.key == movement.key && $0.notes == movement.notes }) {
                movements[i].sets.append(contentsOf: movement.sets)
            } else {
                // A changed note or mode starts another group in the same session.
                movement.id = UUID()
                movements.append(movement)
            }
        }
        if changed {
            if existing == nil {
                row.id = sessionID
                row.notes = plan.title
                row.startedAt = min(startedAt, now)
                context.insert(row)
            }
            row.finishedAt = max(now, row.finishedAt ?? row.startedAt)
            try row.replaceExercises(movements)
        }
        return row
    }
}

/// A workout as it was before a change, for undo.
struct WorkoutCopy {
    let id: UUID
    let startedAt: Date
    let finishedAt: Date?
    let notes: String
    let exerciseData: Data

    init(_ session: WorkoutSession) {
        id = session.id
        startedAt = session.startedAt
        finishedAt = session.finishedAt
        notes = session.notes
        exerciseData = session.exerciseData
    }
}
