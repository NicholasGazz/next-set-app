import Foundation
import SwiftData

/// Raises a tested 1RM when a set is heavier than it, for the setting in Stats and records.
///
/// A 1RM made this way has the same ID as its set, so correcting or deleting the set also changes the 1RM.
/// A workout holds one for each exercise, from its heaviest set. One that has been changed by hand on the
/// 1RM tab no longer matches its set, and is left alone.
enum RaisedMax {
    private struct Lift: Equatable {
        let key: String
        let name: String
        let kilograms: Double
        let date: Date
    }

    /// Brings the 1RMs in line with one workout. Call it before the save that changes the workout.
    static func update(from old: [WorkoutExercise], startedAt oldStart: Date, to new: [WorkoutExercise], startedAt newStart: Date,
                       raises: Bool, in context: ModelContext) throws {
        let before = lifts(old, startedAt: oldStart), after = lifts(new, startedAt: newStart)
        let changed = Set(before.keys).union(after.keys).filter { before[$0] != after[$0] }
        let exercises = Set(changed.flatMap { [before[$0]?.key, after[$0]?.key].compactMap { $0 } })
        // A 1RM is only taken away once every exercise is worked out, as a set can move to another exercise.
        var spare: [UUID: OneRepMax] = [:]
        var wanted: [(id: UUID, lift: Lift)] = []
        for key in exercises.sorted() {
            let records = try context.fetch(FetchDescriptor<OneRepMax>(predicate: #Predicate { $0.exerciseKey == key }))
            let own = records.filter { before[$0.id]?.key == key && before[$0.id]?.kilograms == $0.kilograms }
            for record in own { spare[record.id] = record }
            guard raises || !own.isEmpty else { continue }
            // Without a 1RM from this workout, only what was just saved can raise it: one that was deleted by hand stays deleted.
            let sets = after.filter { id, lift in
                lift.key == key && (!own.isEmpty || before[id]?.key != key || before[id]?.kilograms != lift.kilograms)
            }
            guard let top = sets.max(by: { a, b in
                a.value.kilograms == b.value.kilograms ? a.value.date > b.value.date : a.value.kilograms < b.value.kilograms
            }) else { continue }
            var others = records.filter { spare[$0.id] == nil }
            // A later 1RM doesn't undo an earlier one.
            if !own.isEmpty { others.removeAll { $0.date > top.value.date } }
            // The first 1RM for an exercise is always entered by hand.
            guard let best = others.map(\.kilograms).max() ?? (own.isEmpty ? nil : 0), top.value.kilograms > best else { continue }
            wanted.append((top.key, top.value))
        }
        for (id, lift) in wanted {
            if let record = spare.removeValue(forKey: id) {
                record.exerciseKey = lift.key
                record.exerciseName = lift.name
                record.kilograms = lift.kilograms
                record.date = lift.date
            } else if try context.fetchCount(FetchDescriptor<OneRepMax>(predicate: #Predicate { $0.id == id })) == 0 {
                let record = OneRepMax(exerciseKey: lift.key, exerciseName: lift.name, date: lift.date, kilograms: lift.kilograms)
                record.id = id
                context.insert(record)
            }
        }
        for record in spare.values { context.delete(record) }
    }

    /// Which of these sets hold a 1RM now.
    static func sets(among ids: [UUID], in context: ModelContext) -> Set<UUID> {
        guard !ids.isEmpty else { return [] }
        let found = try? context.fetch(FetchDescriptor<OneRepMax>(predicate: #Predicate<OneRepMax> { ids.contains($0.id) }))
        return Set((found ?? []).map(\.id))
    }

    /// The sets that can raise a 1RM, by ID: a weight that was lifted, and not a warm-up.
    private static func lifts(_ movements: [WorkoutExercise], startedAt: Date) -> [UUID: Lift] {
        var result: [UUID: Lift] = [:]
        for movement in movements {
            for set in movement.sets where set.mode == .load && set.kind != .warmUp && set.canComplete {
                guard let done = set.completedAt, let kilograms = set.kilograms else { continue }
                // A workout moved to another day takes its sets with it.
                let date = done >= startedAt && Calendar.current.isDate(done, inSameDayAs: startedAt) ? done : startedAt
                result[set.id] = Lift(key: movement.key, name: movement.name, kilograms: kilograms, date: date)
            }
        }
        return result
    }
}
