import Foundation
import SwiftData

enum TrainingSchemaV5: VersionedSchema {
    static var versionIdentifier = Schema.Version(5, 0, 0)
    static var models: [any PersistentModel.Type] {
        TrainingSchemaV4.models + [OneRepMax.self, HealthWeightChange.self]
    }
}

@Model
final class OneRepMax {
    @Attribute(.unique) var id: UUID
    var exerciseKey: String
    var exerciseName: String
    var date: Date
    var kilograms: Double

    init(exerciseKey: String, exerciseName: String, date: Date, kilograms: Double) {
        id = UUID()
        self.exerciseKey = exerciseKey
        self.exerciseName = exerciseName
        self.date = date
        self.kilograms = kilograms
    }
}
