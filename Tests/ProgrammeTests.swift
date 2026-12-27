import XCTest
import SwiftData
@testable import TrainingLog

final class ProgrammeTests: XCTestCase {
    private func working(_ kg: String, reps: String = "12", rir: Int? = nil) -> LoggedSet {
        LoggedSet(weight: kg, reps: reps, completedAt: .now, rir: rir)
    }

    func testAllProgressionModesUseCompletedCompatibleWorkingSets() throws {
        var exercise = WorkoutExercise(name: "Bench", sets: [], targetSets: 2, lowerReps: 8, upperReps: 12)
        var sets = [working("60"), working("60", reps: "10")]
        func recommendation(_ method: ProgressionMethod) -> Double? {
            exercise.rule = ProgressionRule(method: method)
            return Progression.suggestion(for: exercise, previous: sets)?.kg
        }
        XCTAssertNil(recommendation(.manual))
        XCTAssertEqual(recommendation(.double), 60)
        XCTAssertEqual(recommendation(.linear), 62.5)
        XCTAssertNil(recommendation(.reserve))
        sets[1].reps = "12"
        sets[0].rir = 2; sets[1].rir = 3
        var warm = working("20"); warm.kind = .warmUp
        var draft = working("100"); draft.completedAt = nil
        var assisted = working("10"); assisted.metric = .assisted
        sets += [warm, draft, assisted]
        XCTAssertEqual(recommendation(.double), 62.5)
        XCTAssertEqual(recommendation(.reserve), 62.5)
        sets[0].rir = 1
        XCTAssertEqual(recommendation(.reserve), 60)
        sets[1].completedAt = nil
        XCTAssertNil(recommendation(.double))
        exercise.rule = ProgressionRule(method: .percentage, measuredMax: 100)
        XCTAssertEqual(Progression.suggestion(for: exercise, previous: [])?.kg, 75)
        exercise.rule?.measuredMax = nil
        XCTAssertEqual(Progression.suggestion(for: exercise, previous: [working("60", reps: "10")])?.kg, 60)
        exercise.metric = .assisted
        XCTAssertNil(Progression.suggestion(for: exercise, previous: sets))
    }

    func testLegacyPayloadAndDifferentUnits() throws {
        let json = #"[{"id":"00000000-0000-0000-0000-000000000001","name":"Barbell row","sets":[],"notes":""}]"#
        let old = try JSONDecoder().decode([WorkoutExercise].self, from: Data(json.utf8))
        XCTAssertEqual(old.first?.mode, .load)
        XCTAssertEqual(old.first?.key, "barbell-row")
        let session = WorkoutSession()
        var reps = LoggedSet(reps: "12", completedAt: .now, metric: .bodyweight)
        var seconds = reps; seconds.id = UUID(); seconds.metric = .timed; seconds.reps = "40"
        XCTAssertTrue(reps.canComplete); XCTAssertTrue(seconds.canComplete)
        reps.metric = .added
        XCTAssertFalse(reps.canComplete)
        try session.replaceExercises([WorkoutExercise(name: "Hold", sets: [seconds], metric: .timed)])
        session.finishedAt = .now
        XCTAssertTrue(StrengthPoint.history([session], exercise: "Hold").isEmpty)
        XCTAssertEqual(StrengthPoint.history([session], exercise: "Hold", metric: .timed).first?.reps, 40)
    }

    /// Rotations are hidden in the app but stay in the database and in backups.
    @MainActor
    func testRotationAcrossDSTAndBackupRoundTrip() throws {
        let schema = TrainingStore.currentSchema
        func store() throws -> ModelContainer {
            try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Australia/Sydney"))
        let start = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 10, day: 3)))
        func day(_ n: Int) -> Date { calendar.date(byAdding: .day, value: n, to: start)! }
        let source = try store()
        let item = PlanMovement(name: "Barbell row", catalogueID: "barbell-row", rule: ProgressionRule(method: .double))
        let plan = try TrainingPlan(title: "Pull", programme: "Split", weekday: 1, items: [item])
        let slots = [CycleSlot(planID: plan.id, day: 1)]
        let cycle = try ProgrammeCycle(name: "Split", start: start, length: 3, slots: slots)
        cycle.end = day(5)
        source.mainContext.insert(plan); source.mainContext.insert(cycle); try source.mainContext.save()
        XCTAssertNil(cycle.day(on: day(-1), calendar: calendar))
        XCTAssertEqual(cycle.day(on: day(2), calendar: calendar), 3)
        XCTAssertEqual(cycle.day(on: day(3), calendar: calendar), 1)
        XCTAssertNil(cycle.day(on: day(6), calendar: calendar))
        let data = try JSONEncoder().encode(TrainingBackup(source.mainContext))
        let archive = try JSONDecoder().decode(TrainingBackup.self, from: data)
        let dest = try store()
        XCTAssertEqual(try archive.merge(into: dest.mainContext), 2)
        XCTAssertEqual(try archive.merge(into: dest.mainContext), 0)
        let restored = try XCTUnwrap(dest.mainContext.fetch(FetchDescriptor<ProgrammeCycle>()).first)
        XCTAssertEqual(try restored.slots(), slots)
        let template = try XCTUnwrap(dest.mainContext.fetch(FetchDescriptor<TrainingPlan>()).first)
        XCTAssertEqual(try template.session().exercises().first?.rule?.method, .double)
    }

    @MainActor
    func testV3UpgradeReopensExistingRecordsAndReadsVersionOneArchive() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("v3.store")
        let ids = try autoreleasepool { () -> [UUID] in
            let schema = Schema(versionedSchema: TrainingSchemaV3.self)
            let config = ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
            let old = try ModelContainer(for: schema, configurations: [config])
            let plan = try TrainingPlan(title: "Push", programme: "Split", weekday: 2, items: [])
            let archivedItems = #"[{"id":"00000000-0000-0000-0000-000000000002","name":"Barbell bench press","sets":2,"lower":8,"upper":12,"weight":"50"}]"#
            plan.movements = Data(archivedItems.utf8)
            let workout = WorkoutSession()
            workout.exerciseData = Data(#"[{"id":"00000000-0000-0000-0000-000000000003","name":"Deadlift","sets":[],"notes":"Draft"}]"#.utf8)
            let photo = ProgressPhoto(pose: "Front", data: Data([1, 2, 3]), kilograms: nil)
            let measure = BodyMeasurement(site: "Waist", value: 80)
            let weight = WeighIn(kilograms: 80)
            old.mainContext.insert(plan); old.mainContext.insert(workout); old.mainContext.insert(photo)
            old.mainContext.insert(measure); old.mainContext.insert(weight); try old.mainContext.save()
            return [plan.id, workout.id, photo.id, measure.id, weight.id]
        }
        let updated = try TrainingStore.open(at: url)
        let context = updated.mainContext
        let plan = try XCTUnwrap(context.fetch(FetchDescriptor<TrainingPlan>()).first)
        XCTAssertEqual(plan.id, ids[0]); XCTAssertEqual(try plan.items().first?.weight, "50")
        let session = try XCTUnwrap(context.fetch(FetchDescriptor<WorkoutSession>()).first)
        XCTAssertEqual(session.id, ids[1]); XCTAssertNil(session.finishedAt)
        XCTAssertEqual(try session.exercises().first?.mode, .load)
        let photo = try XCTUnwrap(context.fetch(FetchDescriptor<ProgressPhoto>()).first)
        XCTAssertEqual(photo.id, ids[2]); XCTAssertEqual(photo.imageData, Data([1, 2, 3]))
        XCTAssertEqual(try context.fetch(FetchDescriptor<BodyMeasurement>()).first?.id, ids[3])
        XCTAssertEqual(try context.fetch(FetchDescriptor<WeighIn>()).first?.id, ids[4])
        let legacy = #"{"version":1,"weights":[{"id":"00000000-0000-0000-0000-000000000004","date":0,"kg":70}],"workouts":[],"plans":[],"photos":[],"measurements":[]}"#
        let backup = try JSONDecoder().decode(TrainingBackup.self, from: Data(legacy.utf8))
        XCTAssertEqual(try backup.merge(into: context), 1)
        XCTAssertEqual(try backup.merge(into: context), 0)
    }

    func testWorkoutPrefillAndMuscleCountsUseMatchingHistory() throws {
        let plan = try TrainingPlan(title: "Push", programme: "Split", weekday: 0, items: [
            PlanMovement(name: "Barbell bench press", sets: 2, catalogueID: "bench-press", rule: ProgressionRule(method: .double))
        ])
        let earlier = WorkoutSession()
        earlier.startedAt = .now.addingTimeInterval(-3600)
        earlier.finishedAt = .now.addingTimeInterval(-600)
        var warm = working("20"); warm.kind = .warmUp
        let exercise = WorkoutExercise(name: "Barbell bench press", sets: [warm, working("50"), working("60")])
        try earlier.replaceExercises([exercise])
        let draft = try plan.session(history: [earlier])
        let new = try XCTUnwrap(draft.exercises().first)
        XCTAssertEqual(new.sets.map(\.weight), ["50", "60"])
        XCTAssertTrue(new.sets.allSatisfy { $0.reps.isEmpty && $0.completedAt == nil })
        XCTAssertEqual(try plan.items().first?.weight, "")
        let interval = DateInterval(start: earlier.startedAt, duration: 7200)
        let totals = MuscleSets.totals([earlier, draft], interval: interval)
        let entry = try XCTUnwrap(ExerciseCatalogue.byID["bench-press"])
        for muscle in entry.primary { XCTAssertEqual(totals[muscle]?.direct, 2) }
        for muscle in Set(entry.secondary).subtracting(entry.primary) {
            XCTAssertEqual(totals[muscle]?.indirect, 2)
            XCTAssertEqual(totals[muscle]?.sessions.count, 1)
        }
    }

    func testCSVPreservesMetricMeaningAndQuotesNotes() throws {
        let session = WorkoutSession()
        session.notes = "=test,\"quoted\""
        let set = LoggedSet(reps: "30", completedAt: .now, metric: .timed)
        try session.replaceExercises([WorkoutExercise(name: "Hold", sets: [set], metric: .timed)])
        let csv = String(decoding: try TrainingCSV.workouts([session]), as: UTF8.self)
        XCTAssertTrue(csv.contains("\"'=test,\"\"quoted\"\"\""))
        XCTAssertTrue(csv.contains("\"Timed hold\",\"\",\"\",\"30\""))
        let body = String(decoding: TrainingCSV.physique([], [BodyMeasurement(site: "Body fat", value: 15)]), as: UTF8.self)
        XCTAssertTrue(body.contains("\"Body fat\",\"15.0\",\"%\""))
    }

    func testOfflineCatalogueHasNamesAndHiddenMuscleTagsOnly() throws {
        XCTAssertEqual(ExerciseCatalogue.entries.count, 708)
        XCTAssertEqual(Set(ExerciseCatalogue.entries.map(\.id)).count, 708)
        for id in ExerciseCatalogue.aliases.values { XCTAssertNotNil(ExerciseCatalogue.byID[id]) }
        XCTAssertTrue(ExerciseCatalogue.entries.allSatisfy { !$0.name.isEmpty })
        XCTAssertFalse(ExerciseCatalogue.entries.filter { !$0.primary.isEmpty }.isEmpty)
        let folder = try XCTUnwrap(Bundle.main.url(forResource: "ExerciseCatalogue", withExtension: nil))
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertFalse(files.contains { $0.hasSuffix(".webp") })
        XCTAssertTrue(files.contains("LICENSE-DATA.md"))
    }

    func testSparseSetsKeepTheirOwnLastResultAndBestRepsAtEachLoad() throws {
        var exercise = WorkoutExercise(name: "Bench press")
        exercise.sets = [LoggedSet(weight: "70", reps: "10"), LoggedSet(weight: "70", reps: "8"), LoggedSet(weight: "60", reps: "12")]
        func session(_ rows: [WorkoutExercise], secondsAgo: Double) throws -> WorkoutSession {
            let date = Date.now.addingTimeInterval(-secondsAgo)
            let workout = WorkoutSession()
            workout.startedAt = date
            workout.finishedAt = date
            try workout.replaceExercises(ProgrammeEntry.completed(rows, at: date))
            return workout
        }
        let old = try session([exercise], secondsAgo: 300)
        exercise.sets[0].reps = "9"
        exercise.sets[1].reps = ""
        exercise.sets[2].weight = "70"
        exercise.sets[2].reps = "7"
        let recent = try session([exercise], secondsAgo: 100)
        let comparisons = ProgrammeEntry.comparisons(exercise, history: [old, recent])
        XCTAssertEqual(comparisons.last[0]?.reps, "9")
        XCTAssertEqual(comparisons.last[1]?.reps, "8")
        XCTAssertEqual(comparisons.last[2]?.reps, "7")
        XCTAssertEqual(comparisons.best(for: 0, entry: exercise.sets[0]), 10)
        XCTAssertEqual(comparisons.last(for: 0, entry: exercise.sets[0]), 9, "The newest one, not the best")
        XCTAssertEqual(comparisons.lastAtLoad[2], [60: 12, 70: 7])
        XCTAssertEqual(comparisons.best(for: 2, entry: exercise.sets[2]), 7)
        XCTAssertEqual(try recent.exercises().first?.sets.map(\.programmeSetIndex), [0, 2])
    }
}
