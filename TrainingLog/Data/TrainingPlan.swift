import Foundation
import SwiftData

enum TrainingSchemaV3: VersionedSchema {
    static var versionIdentifier = Schema.Version(3, 0, 0)
    static var models: [any PersistentModel.Type] { TrainingSchemaV2.models + [TrainingPlan.self, ProgressPhoto.self, BodyMeasurement.self] }
}

struct PlanMovement: Codable, Identifiable {
    var id = UUID()
    var name = ""
    var sets = 3
    var lower = 8
    var upper = 12
    var weight = ""
    var catalogueID: String?
    var metric: ExerciseMetric?
    var rule: ProgressionRule?
    var notes: String?
    var deloadPercent: Int?
    /// When the planned weight was last changed. Sets open at what was lifted since then, not at
    /// the plan. Nil in plans saved before 2.1.
    var weightSetAt: Date?
    static let maxSets = 1_000
    var prescription: String { "\(sets) × \(lower)–\(upper) \((metric ?? .load) == .timed ? "s" : "reps")" }

    /// This exercise as it is logged in a workout, without its sets.
    func exercise(planID: UUID) -> WorkoutExercise {
        var exercise = WorkoutExercise(name: name)
        exercise.sourcePlanID = planID
        exercise.sourceMovementID = id
        exercise.catalogueID = catalogueID
        exercise.metric = metric
        exercise.rule = rule
        exercise.targetSets = sets
        exercise.lowerReps = lower
        exercise.upperReps = upper
        exercise.notes = notes ?? ""
        exercise.isDeload = deloadPercent != nil ? true : nil
        return exercise
    }
}

@Model
final class TrainingPlan {
    @Attribute(.unique) var id: UUID
    var title: String
    var programme: String
    var weekday: Int
    var movements: Data

    init(title: String, programme: String, weekday: Int, items: [PlanMovement]) throws {
        self.id = UUID()
        self.title = title
        self.programme = programme
        self.weekday = weekday
        self.movements = try JSONEncoder().encode(items)
    }

    /// Earlier versions saved copied weights as "80.0". They read back as "80".
    func items() throws -> [PlanMovement] {
        try WorkoutPayloads.plans.decode(movements).map { item -> PlanMovement in
            guard let kg = LoggedSet(weight: item.weight).kilograms else { return item }
            var tidy = item
            tidy.weight = kg.kilogramText
            return tidy
        }
    }

    /// Planned weights that this changes are stamped with `date`, so the next session opens at them.
    func replaceItems(_ items: [PlanMovement], at date: Date = .now) throws {
        let earlier = (try? self.items()) ?? []
        let weights = Dictionary(earlier.map { ($0.id, $0.weight) }, uniquingKeysWith: { first, _ in first })
        let stamped = items.map { item -> PlanMovement in
            guard let weight = weights[item.id],
                  LoggedSet(weight: weight).kilograms != LoggedSet(weight: item.weight).kilograms else { return item }
            var changed = item
            changed.weightSetAt = date
            return changed
        }
        movements = try JSONEncoder().encode(stamped)
    }
    func session(history: [WorkoutSession] = []) throws -> WorkoutSession {
        let workout = WorkoutSession()
        workout.notes = title
        try workout.replaceExercises(items().map { item in
            guard (1...PlanMovement.maxSets).contains(item.sets) else { throw CocoaError(.fileReadCorruptFile) }
            var exercise = item.exercise(planID: id)
            let previous = Progression.previous(exercise, in: history, before: workout.startedAt).filter { $0.kind == .working }
            exercise.sets = (0..<item.sets).map { index in
                var set = LoggedSet()
                set.metric = item.metric
                set.weight = item.weight.isEmpty && previous.indices.contains(index) ? previous[index].weight : item.weight
                return set
            }
            return exercise
        })
        return workout
    }
}

@Model
final class ProgressPhoto {
    @Attribute(.unique) var id: UUID
    var date: Date
    var pose: String
    var kilograms: Double?
    @Attribute(.externalStorage) var imageData: Data
    init(pose: String, data: Data, kilograms: Double?) {
        id = UUID(); date = .now; self.pose = pose
        imageData = data; self.kilograms = kilograms
    }
}

@Model
final class BodyMeasurement {
    @Attribute(.unique) var id: UUID
    var date: Date
    var site: String
    var value: Double
    init(site: String, value: Double) {
        id = UUID(); date = .now; self.site = site; self.value = value
    }
}

struct StrengthPoint: Identifiable {
    let id: UUID
    let date: Date
    let sets: [LoggedSet]
    var weight: Double { sets.compactMap(\.kilograms).max() ?? 0 }
    var reps: Double { Double(sets.compactMap { Int($0.reps) }.max() ?? 0) }
    var volume: Double { sets.reduce(0) { $0 + ($1.kilograms ?? 0) * (Double($1.reps) ?? 0) } }
    // Epley estimate for sets of 2–10 reps; singles use the lifted load.
    var estimatedMax: Double? {
        sets.compactMap { set -> Double? in
            guard let kg = set.kilograms, let reps = Int(set.reps), (1...10).contains(reps) else { return nil }
            return reps == 1 ? kg : kg * (1 + Double(reps) / 30)
        }.max()
    }
    // Brzycki estimate for sets of 2–10 reps; singles use the lifted load.
    var brzyckiMax: Double? {
        sets.compactMap { set -> Double? in
            guard let kg = set.kilograms, let reps = Int(set.reps), (1...10).contains(reps) else { return nil }
            return reps == 1 ? kg : kg * 36 / Double(37 - reps)
        }.max()
    }
    static func history(_ sessions: [WorkoutSession], exercise: String, metric: ExerciseMetric = .load,
                        exerciseKey: String? = nil) -> [StrengthPoint] {
        sessions.compactMap { session in
            guard session.finishedAt != nil, let items = try? session.exercises() else { return nil }
            let sets = items.filter { $0.key == (exerciseKey ?? ExerciseCatalogue.key(exercise)) }.flatMap(\.sets)
                .filter { $0.mode == metric && $0.completedAt != nil && $0.kind != .warmUp && $0.canComplete }
            guard !sets.isEmpty else { return nil }
            return StrengthPoint(id: session.id, date: session.startedAt, sets: sets)
        }.sorted { $0.date < $1.date }
    }
}
