import XCTest
import SwiftData
@testable import TrainingLog

final class WorkoutUpgradeTests: XCTestCase {
    @MainActor
    func testBuildOneUpgradeAndWorkoutDraftRoundTrip() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("default.store")
        let id = try autoreleasepool {
            let schema = Schema(versionedSchema: TrainingSchemaV1.self)
            let config = ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
            let store = try ModelContainer(for: schema, configurations: [config])
            let entry = WeighIn(kilograms: 75.25)
            store.mainContext.insert(entry)
            try store.mainContext.save()
            return entry.id
        }
        try autoreleasepool {
            let store = try TrainingStore.open(at: url)
            let weights = try store.mainContext.fetch(FetchDescriptor<WeighIn>())
            XCTAssertEqual(weights.first?.id, id)
            XCTAssertEqual(weights.first?.kilograms, 75.25)
            let workout = WorkoutSession()
            var exercise = WorkoutExercise(name: "Barbell row")
            var draft = LoggedSet()
            draft.weight = "32.5"
            XCTAssertFalse(draft.canComplete)
            exercise.sets = [draft]
            try workout.replaceExercises([exercise])
            store.mainContext.insert(workout)
            try store.mainContext.save()
        }
        let reopened = try TrainingStore.open(at: url)
        let workout = try XCTUnwrap(reopened.mainContext.fetch(FetchDescriptor<WorkoutSession>()).first)
        XCTAssertNil(workout.finishedAt)
        var set = try XCTUnwrap(workout.exercises().first?.sets.first)
        XCTAssertEqual(set.kilograms, 32.5)
        XCTAssertNil(set.completedAt)
        set.reps = "8"
        XCTAssertTrue(set.canComplete)
    }
}
