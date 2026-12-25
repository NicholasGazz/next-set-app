import Foundation
import SwiftData

enum TrainingSchemaV2: VersionedSchema {
    static var versionIdentifier = Schema.Version(2, 0, 0)
    static var models: [any PersistentModel.Type] { [WeighIn.self, WorkoutSession.self] }
}

enum SetKind: String, Codable, CaseIterable {
    case warmUp = "Warm-up", working = "Working", drop = "Drop", failure = "Failure"

    /// A set taken to failure is still one of the day's working sets.
    var isWorking: Bool { self == .working || self == .failure }
}

struct LoggedSet: Identifiable, Codable, Equatable {
    var id = UUID()
    var weight = ""
    var reps = ""
    var kind = SetKind.working
    var completedAt: Date?
    var programmeSetIndex: Int?
    var metric: ExerciseMetric?
    var rir: Int?
    var rpe: Double?
    var mode: ExerciseMetric { metric ?? .load }

    var kilograms: Double? {
        let value = weight.replacingOccurrences(of: ",", with: ".")
        guard let kg = Double(value), kg.isFinite, kg > 0 else { return nil }
        return kg
    }

    var canComplete: Bool { (!mode.usesLoad || kilograms != nil) && (Int(reps) ?? 0) > 0 }
    var summary: String {
        if mode == .timed { return "\(reps) s" }
        if mode == .bodyweight { return "\(reps) reps" }
        return "\(kilograms?.kilogramText ?? weight) \(mode.loadLabel) × \(reps)"
    }

    /// The set under a heading that already says what kind of weight it is: "22.5 kg × 8".
    var line: String { mode.usesLoad ? "\(kilograms?.kilogramText ?? weight) kg × \(reps)" : summary }
    /// The same without the unit, for "Last 120 × 7".
    var shortSummary: String { mode.usesLoad ? "\(kilograms?.kilogramText ?? weight) × \(reps)" : summary }
    /// The set on its own, away from its heading: "22.5 kg assistance × 8".
    var detail: String { mode.usesLoad ? "\(loadText) × \(reps)" : summary }
    /// The weight and what kind it is: "22.5 kg assistance".
    fileprivate var loadText: String {
        "\(kilograms?.kilogramText ?? weight) kg" + (mode == .assisted ? " assistance" : mode == .added ? " added" : "")
    }
}

struct WorkoutExercise: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var sets: [LoggedSet] = []
    var notes = ""
    var catalogueID: String?
    var metric: ExerciseMetric?
    var rule: ProgressionRule?
    var targetSets: Int?
    var isDeload: Bool?
    var sourcePlanID: UUID?
    var sourceMovementID: UUID?
    var lowerReps: Int?
    var upperReps: Int?
    /// Added on the logging screen for one workout. It may have been added to the program as well.
    var addedForDay: Bool?
    /// The planned exercise this one was swapped in for, with its name at the time.
    var replacesMovementID: UUID?
    var replacesName: String?
    var key: String { ExerciseCatalogue.key(name, id: catalogueID) }

    /// The completed sets on one line, e.g. "120 kg × 8, 7, 7, then 110 kg × 6".
    var setsLine: String {
        var groups: [(load: String, reps: [String])] = []
        for set in sets where set.canComplete {
            let load = set.mode.usesLoad ? set.loadText : ""
            if groups.last?.load == load { groups[groups.count - 1].reps.append(set.reps) } else { groups.append((load, [set.reps])) }
        }
        let unit = mode == .timed ? " s" : mode == .bodyweight ? " reps" : ""
        return groups.map { ($0.load.isEmpty ? "" : $0.load + " × ") + $0.reps.joined(separator: ", ") + unit }.joined(separator: ", then ")
    }

    var mode: ExerciseMetric { metric ?? .load }
}

@Model
final class WorkoutSession {
    @Attribute(.unique) var id: UUID
    var startedAt: Date
    var finishedAt: Date?
    var notes: String
    var exerciseData: Data

    init() {
        id = UUID()
        startedAt = .now
        notes = ""
        exerciseData = Data("[]".utf8)
    }

    func exercises() throws -> [WorkoutExercise] {
        try WorkoutPayloads.workouts.decode(exerciseData)
    }

    func replaceExercises(_ exercises: [WorkoutExercise]) throws {
        exerciseData = try JSONEncoder().encode(exercises)
    }
}
