import Foundation
import SwiftData
import Observation

/// A counter that goes up after every change to workouts. Screens that read the set table or
/// summaries reload when it changes, instead of comparing their data on every redraw.
@Observable final class DataRevision {
    static let shared = DataRevision()
    private(set) var value = 0
    func bump() { value += 1 }
}

/// The one place that changes workouts. It keeps the set table and summaries in step with
/// them, saves once per change and undoes the whole change if any part fails.
struct TrainingRepository {
    let context: ModelContext
    /// Whether a set heavier than the exercise's 1RM raises it.
    var raisesMaxes = Appearance.shared.custom.raisesMaxes

    /// Saves the completed sets from a programme day. A second save of the same day
    /// adds to the same workout.
    @discardableResult
    func saveDay(_ entries: [WorkoutExercise], plan: TrainingPlan, sessionID: UUID, startedAt: Date,
                 now: Date = .now, saveLoadsToPlan: Bool = false) throws -> WorkoutSession {
        try commit { () throws -> WorkoutSession in
            let old = try SessionEntry.find(sessionID, in: context)?.exercises() ?? []
            let session = try SessionEntry.append(entries, plan: plan, sessionID: sessionID,
                                                  startedAt: startedAt, now: now, in: context)
            if saveLoadsToPlan { try Self.copyLoads(from: entries, to: plan, at: now) }
            try WorkoutSetIndex.update(session, in: context)
            try updateMaxes(from: old, startedAt: session.startedAt, to: session)
            return session
        }
    }

    // MARK: One set at a time

    /// Saves ticked sets into the day's workout, starting it if this is the first. Each set carries its
    /// row in `programmeSetIndex`. A set that is already saved is left alone.
    @discardableResult
    func saveSets(_ sets: [(movement: WorkoutExercise, set: LoggedSet)], plan: TrainingPlan, sessionID: UUID,
                  startedAt: Date, now: Date = .now) throws -> WorkoutSession {
        try commit { () throws -> WorkoutSession in
            let old = try SessionEntry.find(sessionID, in: context)?.exercises() ?? []
            let session = try SessionEntry.add(sets, plan: plan, sessionID: sessionID, startedAt: startedAt,
                                               now: now, in: context)
            try WorkoutSetIndex.update(session, in: context)
            try updateMaxes(from: old, startedAt: session.startedAt, to: session)
            return session
        }
    }

    /// Corrects one saved set. When it was done and its row stay as they were.
    func correctSet(_ set: LoggedSet, in sessionID: UUID) throws {
        try change(sessionID) { movements in
            for i in movements.indices {
                guard let j = movements[i].sets.firstIndex(where: { $0.id == set.id }) else { continue }
                var corrected = set
                corrected.completedAt = movements[i].sets[j].completedAt
                corrected.programmeSetIndex = movements[i].sets[j].programmeSetIndex
                movements[i].sets[j] = corrected
            }
        }
    }

    /// Deletes one saved set. An exercise with no sets left goes with it, and so does an empty workout.
    func deleteSet(_ id: UUID, in sessionID: UUID) throws {
        try change(sessionID) { movements in
            for i in movements.indices.reversed() where movements[i].sets.contains(where: { $0.id == id }) {
                movements[i].sets.removeAll { $0.id == id }
                if movements[i].sets.isEmpty { movements.remove(at: i) }
            }
        }
    }

    /// Changes the note on an exercise that already has saved sets.
    func changeNote(_ notes: String, movementID: UUID, in sessionID: UUID) throws {
        try change(sessionID) { movements in
            if let i = movements.lastIndex(where: { $0.sourceMovementID == movementID }) { movements[i].notes = notes }
        }
    }

    /// Puts a workout, a program day or both back as they were before the last change.
    func undo(workout copy: WorkoutCopy?, plan: TrainingPlan, movements: Data?) throws {
        try commit { () throws -> Void in
            if let copy {
                let existing = try SessionEntry.find(copy.id, in: context)
                let old = (try? existing?.exercises()) ?? []
                let oldStart = existing?.startedAt ?? copy.startedAt
                let session = existing ?? WorkoutSession()
                if existing == nil {
                    session.id = copy.id
                    context.insert(session)
                }
                session.startedAt = copy.startedAt
                session.finishedAt = copy.finishedAt
                session.notes = copy.notes
                session.exerciseData = copy.exerciseData
                try WorkoutSetIndex.update(session, in: context)
                try updateMaxes(from: old, startedAt: oldStart, to: session)
            }
            if let movements { plan.movements = movements }
        }
    }

    /// Changes a program day from the logging screen, when the owner chose to.
    func changeProgram(_ plan: TrainingPlan, to items: [PlanMovement], at date: Date = .now) throws {
        try commit { () throws -> Void in try plan.replaceItems(items, at: date) }
    }

    private func change(_ sessionID: UUID, _ edit: (inout [WorkoutExercise]) -> Void) throws {
        try commit { () throws -> Void in
            guard let session = try SessionEntry.find(sessionID, in: context) else { throw CocoaError(.fileNoSuchFile) }
            let old = try session.exercises()
            var movements = old
            edit(&movements)
            try RaisedMax.update(from: old, startedAt: session.startedAt, to: movements, startedAt: session.startedAt,
                                 raises: raisesMaxes, in: context)
            if movements.allSatisfy({ $0.sets.isEmpty }) {
                try WorkoutSetIndex.remove(session.id, in: context)
                context.delete(session)
            } else {
                try session.replaceExercises(movements)
                try WorkoutSetIndex.update(session, in: context)
            }
        }
    }

    func updateWorkout(_ session: WorkoutSession, start: Date, end: Date, notes: String,
                       exercises: [WorkoutExercise]) throws {
        try commit { () throws -> Void in
            // A damaged workout can still be replaced or deleted.
            let old = (try? session.exercises()) ?? []
            let oldStart = session.startedAt
            try session.replaceExercises(exercises)
            session.startedAt = start
            session.finishedAt = end
            session.notes = notes
            try WorkoutSetIndex.update(session, in: context)
            try updateMaxes(from: old, startedAt: oldStart, to: session)
        }
    }

    func deleteWorkout(_ session: WorkoutSession) throws {
        try commit { () throws -> Void in
            let old = (try? session.exercises()) ?? []
            try RaisedMax.update(from: old, startedAt: session.startedAt, to: [], startedAt: session.startedAt,
                                 raises: raisesMaxes, in: context)
            try WorkoutSetIndex.remove(session.id, in: context)
            context.delete(session)
        }
    }

    private func updateMaxes(from old: [WorkoutExercise], startedAt oldStart: Date, to session: WorkoutSession) throws {
        try RaisedMax.update(from: old, startedAt: oldStart, to: session.exercises(), startedAt: session.startedAt,
                             raises: raisesMaxes, in: context)
    }

    /// Adds a workout read from a backup, which must not be on this phone yet. The caller saves, so a restore
    /// stays one change. Looking for copies of it here would search everything restored so far, every time.
    func insertRestored(id: UUID, start: Date, end: Date?, notes: String, exercises: [WorkoutExercise],
                        known: inout Set<String>) throws {
        let row = WorkoutSession()
        row.id = id
        row.startedAt = start
        row.finishedAt = end
        row.notes = notes
        try row.replaceExercises(exercises)
        context.insert(row)
        try WorkoutSetIndex.update(row, in: context, exercises: &known, isNew: true)
    }

    /// Builds the set table and summaries again from the saved workouts. If the app closes before
    /// it finishes, the marker tells `TrainingStore.open` to start it again at the next launch.
    static func rebuildSetTable(_ container: ModelContainer) throws {
        // A store kept only in memory has no folder for the marker, and nothing to pick up later.
        let url = container.configurations.first?.url
        if let url { try? StoreCheckpoint.markRebuilding(url) }
        try WorkoutSetIndex.rebuild(container)
        if let url { try? StoreCheckpoint.finishRebuilding(url) }
    }

    private func commit<T>(_ change: () throws -> T) throws -> T {
        do {
            let result = try change()
            try context.save()
            DataRevision.shared.bump()
            return result
        } catch {
            context.rollback()
            throw error
        }
    }

    /// The first completed working set of each regular exercise becomes its planned load.
    private static func copyLoads(from entries: [WorkoutExercise], to plan: TrainingPlan, at date: Date) throws {
        var planned = try plan.items()
        for index in planned.indices where entries.indices.contains(index) && planned[index].deloadPercent == nil {
            if let load = entries[index].sets.first(where: { $0.kind.isWorking && $0.canComplete })?.kilograms {
                planned[index].weight = load.kilogramText
            }
        }
        try plan.replaceItems(planned, at: date)
    }
}
