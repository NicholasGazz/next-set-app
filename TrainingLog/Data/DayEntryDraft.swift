import Foundation

struct DayEntryDraft: Codable {
    var movements: [UUID: WorkoutExercise]
    var saveLoads: Bool
    var sessionID: UUID?
    var startedAt: Date?
    /// Exercises added or swapped in for this workout only.
    var today: [WorkoutExercise]? = nil
    /// When the draft was last changed. Extra sets and exercises only last for that day.
    var changedAt: Date? = nil

    static func key(_ day: UUID) -> String { "dayEntryDraft." + day.uuidString }

    var hasReps: Bool {
        movements.values.contains { movement in movement.sets.contains { !$0.reps.isEmpty } }
    }

    /// Typing reps starts a workout; changing a weight or a note doesn't. A draft with no reps keeps
    /// its changes but not their time, or the next workout would be dated back to them. It also lets
    /// go of the workout it was made in, unless that was today.
    static func read(for day: UUID, defaults: UserDefaults = .standard) -> Self? {
        guard let data = defaults.data(forKey: key(day)),
              var draft = try? JSONDecoder().decode(Self.self, from: data) else { return nil }
        if !draft.hasReps {
            let today = (draft.startedAt ?? draft.changedAt).map { Calendar.current.isDateInToday($0) } ?? false
            if !today { draft.sessionID = nil }
            draft.startedAt = nil
        }
        return draft
    }

    func store(for day: UUID, defaults: UserDefaults = .standard) throws {
        defaults.set(try JSONEncoder().encode(self), forKey: Self.key(day))
    }

    static func clear(_ day: UUID, defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: key(day))
    }

    func apply(to entries: inout [WorkoutExercise], plan: [PlanMovement]) {
        for i in entries.indices {
            guard let saved = movements[plan[i].id], saved.key == entries[i].key,
                  saved.mode == entries[i].mode else { continue }
            entries[i].notes = saved.notes
            for row in entries[i].sets.indices where saved.sets.indices.contains(row) {
                entries[i].sets[row] = saved.sets[row]
            }
        }
    }
}
