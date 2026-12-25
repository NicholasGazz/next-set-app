import Foundation
import SwiftData

enum TrainingSchemaV6: VersionedSchema {
    static var versionIdentifier = Schema.Version(6, 0, 0)
    static var models: [any PersistentModel.Type] {
        TrainingSchemaV5.models + [CustomExercise.self]
    }
}

@Model
final class CustomExercise {
    @Attribute(.unique) var key: String
    var name: String

    init(name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.name = trimmed
        key = ExerciseCatalogue.key(trimmed)
    }

    static func canSave(_ name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && ExerciseCatalogue.key(trimmed).hasPrefix("custom:")
    }
}
