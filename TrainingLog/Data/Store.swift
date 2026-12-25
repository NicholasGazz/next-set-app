import Foundation
import SwiftData

enum TrainingSchemaV1: VersionedSchema {
    static var versionIdentifier = Schema.Version(1, 0, 0)
    static var models: [any PersistentModel.Type] { [WeighIn.self] }

    @Model
    final class WeighIn {
        @Attribute(.unique) var id: UUID
        var recordedAt: Date
        var kilograms: Double

        init(kilograms: Double, recordedAt: Date = .now) {
            self.id = UUID()
            self.recordedAt = recordedAt
            self.kilograms = kilograms
        }
    }
}

typealias WeighIn = TrainingSchemaV1.WeighIn

enum TrainingMigrations: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] {
        [TrainingSchemaV1.self, TrainingSchemaV2.self, TrainingSchemaV3.self, TrainingSchemaV4.self,
         TrainingSchemaV5.self, TrainingSchemaV6.self, TrainingSchemaV7.self, TrainingSchemaV8.self,
         TrainingSchemaV9.self]
    }
    static var stages: [MigrationStage] {
        [.lightweight(fromVersion: TrainingSchemaV1.self, toVersion: TrainingSchemaV2.self),
         .lightweight(fromVersion: TrainingSchemaV2.self, toVersion: TrainingSchemaV3.self),
         .lightweight(fromVersion: TrainingSchemaV3.self, toVersion: TrainingSchemaV4.self),
         .lightweight(fromVersion: TrainingSchemaV4.self, toVersion: TrainingSchemaV5.self),
         .lightweight(fromVersion: TrainingSchemaV5.self, toVersion: TrainingSchemaV6.self),
         .lightweight(fromVersion: TrainingSchemaV6.self, toVersion: TrainingSchemaV7.self),
         .lightweight(fromVersion: TrainingSchemaV7.self, toVersion: TrainingSchemaV8.self),
         .lightweight(fromVersion: TrainingSchemaV8.self, toVersion: TrainingSchemaV9.self)]
    }
}

enum TrainingStore {
    static var currentSchema: Schema { Schema(versionedSchema: TrainingSchemaV9.self) }

    static func openApplicationStore() throws -> ModelContainer {
        #if DEBUG && targetEnvironment(simulator)
        if let value = ProcessInfo.processInfo.environment["TRAINING_LOG_UI_TEST_ID"],
           let id = UUID(uuidString: value) {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("ui-test-\(id.uuidString).store")
            let store = try open(at: url)
            let context = ModelContext(store)
            if ProcessInfo.processInfo.environment["TRAINING_LOG_DASHBOARD_TEST_DATA"] == "1",
               try context.fetchCount(FetchDescriptor<WorkoutSession>()) == 0 {
                try DashboardTestData.insert(into: context)
            }
            if ProcessInfo.processInfo.environment["TRAINING_LOG_SCREENSHOT_DATA"] == "1",
               try context.fetchCount(FetchDescriptor<WorkoutSession>()) == 0 {
                try DashboardTestData.insertSamples(into: context)
            }
            return store
        }
        #endif
        return try open()
    }

    static var applicationURL: URL {
        ModelConfiguration(schema: currentSchema, cloudKitDatabase: .none).url
    }

    static func open(at url: URL? = nil) throws -> ModelContainer {
        let schema = currentSchema
        let config = url.map { ModelConfiguration(schema: schema, url: $0, cloudKitDatabase: .none) }
            ?? ModelConfiguration(schema: schema, cloudKitDatabase: .none)
        try StoreCheckpoint.prepare(config.url)
        let container = try ModelContainer(for: schema, migrationPlan: TrainingMigrations.self, configurations: [config])
        // The marker is written only after every pre-existing workout is in the set table, summaries and day log.
        if StoreCheckpoint.isFirstOpen(config.url) {
            try WorkoutSetIndex.backfill(container)
            try SummaryTable.backfill(container)
            try DayLog.backfill(container)
            try StoreCheckpoint.markOpened(config.url)
        }
        // A history rebuild that was cut off starts again. If it fails, the app still opens and
        // the next launch tries once more.
        if StoreCheckpoint.isRebuilding(config.url) { try? TrainingRepository.rebuildSetTable(container) }
        // Clean-up never stops the app from opening.
        try? StoreCheckpoint.recordOpen(config.url)
        return container
    }
}
