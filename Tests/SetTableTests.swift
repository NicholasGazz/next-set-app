import XCTest
import SwiftData
@testable import TrainingLog

/// Deterministic workout histories for upgrade, consistency and speed tests.
enum SyntheticHistory {
    static let start = Date(timeIntervalSince1970: 1_600_000_000)
    static let lifts: [(name: String, id: String?, mode: ExerciseMetric)] = [
        ("Barbell Bench Press", "bench-press", .load),
        ("Barbell Back Squat", "squat", .load),
        ("Pull-up", nil, .bodyweight),
        ("Plank", nil, .timed),
        ("Weighted dip", nil, .added)
    ]

    /// One workout every two days. Bench is in every workout; the other lifts alternate.
    static func sessions(_ count: Int) throws -> [WorkoutSession] {
        try (0..<count).map { index in
            let session = WorkoutSession()
            session.startedAt = start.addingTimeInterval(Double(index) * 172_800)
            let done = session.startedAt.addingTimeInterval(3_600)
            session.finishedAt = done
            session.notes = "Synthetic \(index)"
            var movements: [WorkoutExercise] = []
            for (offset, lift) in lifts.enumerated() where offset == 0 || (index + offset) % 2 == 0 {
                var movement = WorkoutExercise(name: lift.name, catalogueID: lift.id, metric: lift.mode)
                movement.isDeload = index % 9 == 8 ? true : nil
                let load = 40 + Double(index % 40) * 2.5
                var sets: [LoggedSet] = []
                if lift.mode.usesLoad {
                    sets.append(LoggedSet(weight: String(load / 2), reps: "8", kind: .warmUp,
                                          completedAt: done, metric: lift.mode))
                }
                for row in 0..<3 {
                    let weight = lift.mode.usesLoad ? String(load) : ""
                    let reps = String(lift.mode == .timed ? 30 + index % 30 : 5 + (index + row) % 6)
                    let kind: SetKind = row == 2 && index % 5 == 0 ? .failure : .working
                    sets.append(LoggedSet(weight: weight, reps: reps, kind: kind, completedAt: done,
                                          programmeSetIndex: row, metric: lift.mode, rir: row))
                }
                movement.sets = sets
                if index % 7 == 0 { movement.notes = "Felt strong" }
                movements.append(movement)
            }
            if index % 13 == 0 {
                movements.append(WorkoutExercise(name: "Barbell Bench Press", notes: "No sets today", catalogueID: "bench-press"))
            }
            try session.replaceExercises(movements)
            return session
        }
    }
}

final class SetTableTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func memoryStore() throws -> ModelContainer {
        let schema = TrainingStore.currentSchema
        return try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
    }

    private func seconds(_ work: () throws -> Void) rethrows -> Double {
        let start = CFAbsoluteTimeGetCurrent()
        try work()
        return CFAbsoluteTimeGetCurrent() - start
    }

    @MainActor
    func testUpgradeFromVersion6KeepsEveryRecordAndBuildsTheSetTable() throws {
        let url = directory.appendingPathComponent("default.store")
        // Large enough that SwiftData keeps it outside the database file.
        let photoBytes = Data((0..<400_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        try autoreleasepool { () throws -> Void in
            let schema = Schema(versionedSchema: TrainingSchemaV6.self)
            let store = try ModelContainer(for: schema, configurations: [
                ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
            ])
            let context = store.mainContext
            context.insert(WeighIn(kilograms: 104, recordedAt: Date(timeIntervalSince1970: 1_700_000_000)))
            let plan = try TrainingPlan(title: "Push", programme: "PPL", weekday: 0,
                                        items: [PlanMovement(name: "Barbell Bench Press", catalogueID: "bench-press")])
            context.insert(plan)
            for workout in try SyntheticHistory.sessions(20) { context.insert(workout) }
            let unfinished = WorkoutSession()
            try unfinished.replaceExercises([WorkoutExercise(name: "Row", sets: [LoggedSet(weight: "60")])])
            context.insert(unfinished)
            context.insert(ProgressPhoto(pose: "Front", data: photoBytes, kilograms: 104))
            context.insert(BodyMeasurement(site: "Waist", value: 88))
            context.insert(OneRepMax(exerciseKey: "bench-press", exerciseName: "Barbell Bench Press", date: .now, kilograms: 120))
            context.insert(CustomExercise(name: "Garage row"))
            context.insert(try ProgrammeCycle(name: "Block", start: .now, length: 7, slots: [CycleSlot(planID: plan.id, day: 1)]))
            try context.save()
        }

        try autoreleasepool { () throws -> Void in
            let store = try TrainingStore.open(at: url)
            let context = store.mainContext
            XCTAssertEqual(try context.fetchCount(FetchDescriptor<WeighIn>()), 1)
            XCTAssertEqual(try context.fetchCount(FetchDescriptor<TrainingPlan>()), 1)
            XCTAssertEqual(try context.fetchCount(FetchDescriptor<WorkoutSession>()), 21)
            XCTAssertEqual(try context.fetchCount(FetchDescriptor<BodyMeasurement>()), 1)
            XCTAssertEqual(try context.fetchCount(FetchDescriptor<OneRepMax>()), 1)
            XCTAssertEqual(try context.fetchCount(FetchDescriptor<CustomExercise>()), 1)
            XCTAssertEqual(try context.fetchCount(FetchDescriptor<ProgrammeCycle>()), 1)
            XCTAssertEqual(try context.fetch(FetchDescriptor<ProgressPhoto>()).first?.imageData, photoBytes)
            XCTAssertEqual(try context.fetchCount(FetchDescriptor<IndexedSession>()), 20)
            XCTAssertGreaterThan(try context.fetchCount(FetchDescriptor<ExerciseSummary>()), 0)
            XCTAssertEqual(try WorkoutSetIndex.mismatches(in: context), [])
            XCTAssertFalse(StoreCheckpoint.isFirstOpen(url))
            let original = StoreCheckpoint.directory(for: url).appendingPathComponent("original")
            XCTAssertTrue(FileManager.default.fileExists(atPath: original.appendingPathComponent(url.lastPathComponent).path))
            // Lose the photo after the upgrade, then recover the pre-upgrade copy.
            for photo in try context.fetch(FetchDescriptor<ProgressPhoto>()) { context.delete(photo) }
            try context.save()
        }

        try StoreCheckpoint.restore(url)
        let recovered = try TrainingStore.open(at: url)
        XCTAssertEqual(try recovered.mainContext.fetch(FetchDescriptor<ProgressPhoto>()).first?.imageData, photoBytes)
        XCTAssertEqual(try recovered.mainContext.fetchCount(FetchDescriptor<WorkoutSession>()), 21)
        XCTAssertEqual(try WorkoutSetIndex.mismatches(in: recovered.mainContext), [])
    }

    /// A phone that installed build 2 has a v7 database with a full set table and no summaries.
    @MainActor
    func testUpgradeFromVersion7AddsSummariesToAnExistingSetTable() throws {
        let url = directory.appendingPathComponent("default.store")
        try autoreleasepool { () throws -> Void in
            let schema = Schema(versionedSchema: TrainingSchemaV7.self)
            let store = try ModelContainer(for: schema, configurations: [
                ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
            ])
            let context = store.mainContext
            var exercises = Set<String>()
            for workout in try SyntheticHistory.sessions(25) {
                context.insert(workout)
                try WorkoutSetIndex.update(workout, in: context, exercises: &exercises, isNew: true,
                                           includeSummaries: false, includeDays: false)
            }
            try context.save()
        }
        let store = try TrainingStore.open(at: url)
        let context = store.mainContext
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<IndexedSession>()), 25)
        XCTAssertGreaterThan(try context.fetchCount(FetchDescriptor<ExerciseSummary>()), 0)
        XCTAssertEqual(try WorkoutSetIndex.mismatches(in: context), [])
    }

    /// A phone on 2.1 has a v8 database: full tables, but no record of when each day was logged.
    @MainActor
    func testUpgradeFromVersion8AddsTheDayLog() throws {
        let url = directory.appendingPathComponent("default.store")
        let plan = UUID()
        try autoreleasepool { () throws -> Void in
            let schema = Schema(versionedSchema: TrainingSchemaV8.self)
            let store = try ModelContainer(for: schema, configurations: [
                ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
            ])
            let context = store.mainContext
            var exercises = Set<String>()
            for (index, workout) in try SyntheticHistory.sessions(130).enumerated() {
                if index == 2 {
                    var movements = try workout.exercises()
                    movements[0].sourcePlanID = plan
                    try workout.replaceExercises(movements)
                }
                context.insert(workout)
                try WorkoutSetIndex.update(workout, in: context, exercises: &exercises, isNew: true, includeDays: false)
            }
            try context.save()
        }
        let store = try TrainingStore.open(at: url)
        let context = store.mainContext
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<IndexedSession>()), 130)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<LoggedDay>()), 1)
        // The day was logged 127 workouts ago, further back than Home used to look.
        let summary = try HomeSummary.load(planIDs: [plan], in: context)
        XCTAssertEqual(summary.lastByPlan[plan], SyntheticHistory.start.addingTimeInterval(2 * 172_800))
        XCTAssertEqual(try WorkoutSetIndex.mismatches(in: context), [])
    }

    @MainActor
    func testHomeDatesFollowSavesEditsAndDeletes() throws {
        let store = try memoryStore()
        let context = store.mainContext
        let repository = TrainingRepository(context: context)
        let push = try TrainingPlan(title: "Push", programme: "PPL", weekday: 0, items: [PlanMovement(name: "Bench", weight: "80")])
        let never = try TrainingPlan(title: "Legs", programme: "PPL", weekday: 0, items: [PlanMovement(name: "Squat")])
        context.insert(push)
        context.insert(never)
        try context.save()
        let first = Date(timeIntervalSince1970: 1_750_000_000)
        let second = first.addingTimeInterval(3 * 86_400)
        func log(_ reps: String, at date: Date) throws -> WorkoutSession {
            var entries = try push.session().exercises()
            entries[0].sets[0].weight = "80"
            entries[0].sets[0].reps = reps
            return try repository.saveDay(entries, plan: push, sessionID: UUID(), startedAt: date, now: date)
        }
        func home() throws -> HomeSummary { try HomeSummary.load(planIDs: [push.id, never.id], in: context, now: second) }

        XCTAssertNil(try home().lastLogged)
        _ = try log("8", at: first)
        let latest = try log("9", at: second)
        XCTAssertEqual(try home().lastByPlan, [push.id: second])
        XCTAssertEqual(try home().topSetByPlan[push.id], "Bench 80 kg × 9")
        XCTAssertEqual(try home().lastLogged, UpNext.Mark(planID: push.id, date: second))

        let moved = first.addingTimeInterval(-86_400)
        try repository.updateWorkout(latest, start: moved, end: moved, notes: "", exercises: latest.exercises())
        XCTAssertEqual(try home().lastByPlan[push.id], first)
        XCTAssertEqual(try home().topSetByPlan[push.id], "Bench 80 kg × 8")
        try repository.deleteWorkout(latest)
        XCTAssertEqual(try home().lastByPlan[push.id], first)
        XCTAssertNil(try home().lastByPlan[never.id])
        XCTAssertEqual(try WorkoutSetIndex.mismatches(in: context), [])
    }

    @MainActor
    func testLiftHistoryPagesHoldEverySetOnceWithoutSplittingWorkouts() throws {
        let store = try memoryStore()
        let context = store.mainContext
        for session in try SyntheticHistory.sessions(40) { context.insert(session) }
        try context.save()
        try WorkoutSetIndex.backfill(store)
        let key = "bench-press"
        let total = try context.fetchCount(FetchDescriptor<IndexedWorkoutSet>(predicate: #Predicate { $0.exerciseKey == key }))

        var whole = LiftHistoryPages()
        try whole.loadNext(key, in: context, size: total + 1)
        XCTAssertTrue(whole.finished)
        XCTAssertEqual(whole.workouts.count, 40)
        XCTAssertEqual(whole.workouts.flatMap(\.lines).count, total)
        XCTAssertEqual(whole.workouts.map(\.date), whole.workouts.map(\.date).sorted(by: >))

        for size in [1, 7, total] {
            var pages = LiftHistoryPages()
            var reads = 0
            while !pages.finished && reads <= total + 1 {
                try pages.loadNext(key, in: context, size: size)
                reads += 1
                // Whatever is on show is complete.
                for workout in pages.workouts {
                    let expected = whole.workouts.first { $0.id == workout.id }
                    XCTAssertEqual(workout.lines.map(\.summary), expected?.lines.map(\.summary))
                }
            }
            XCTAssertTrue(pages.finished)
            XCTAssertEqual(pages.workouts.map(\.id), whole.workouts.map(\.id))
            XCTAssertEqual(pages.workouts.flatMap(\.lines).map(\.note), whole.workouts.flatMap(\.lines).map(\.note))
        }

        var none = LiftHistoryPages()
        try none.loadNext("never-logged", in: context)
        XCTAssertTrue(none.finished && none.workouts.isEmpty)
    }

    @MainActor
    func testSetTableStaysInStepThroughSaveEditDeleteRestoreAndRebuild() throws {
        let store = try memoryStore()
        let context = store.mainContext
        let repository = TrainingRepository(context: context)
        let bench = PlanMovement(name: "Barbell Bench Press", sets: 2, weight: "80", catalogueID: "bench-press")
        let plank = PlanMovement(name: "Plank", sets: 1, metric: .timed)
        let plan = try TrainingPlan(title: "Push", programme: "PPL", weekday: 0, items: [bench, plank])
        context.insert(plan)
        try context.save()

        var entries = try plan.session().exercises()
        entries[0].sets[0].reps = "8"
        entries[0].sets[1].reps = "7"
        entries[1].sets[0].reps = "45"
        let now = Date(timeIntervalSince1970: 1_750_000_000)
        let saved = try repository.saveDay(entries, plan: plan, sessionID: UUID(), startedAt: now.addingTimeInterval(-1_800),
                                           now: now, saveLoadsToPlan: true)
        XCTAssertEqual(try WorkoutSetIndex.mismatches(in: context), [])
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<IndexedWorkoutSet>()), 3)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<ExerciseSummary>()), 2)
        XCTAssertEqual(try plan.items().first?.weight, "80")

        var edited = try saved.exercises()
        edited[0].sets[0].weight = "82.5"
        try repository.updateWorkout(saved, start: saved.startedAt.addingTimeInterval(-600), end: now,
                                     notes: "Edited", exercises: edited)
        XCTAssertEqual(try WorkoutSetIndex.mismatches(in: context), [])
        let history = try SetTable.strengthHistory("bench-press", mode: .load, in: context)
        XCTAssertEqual(history.count, 1)
        XCTAssertEqual(history.first?.weight, 82.5)
        XCTAssertEqual(history.first?.date, saved.startedAt)
        XCTAssertEqual(try SummaryTable.rows("bench-press", mode: .load, in: context).first?.topKilograms, 82.5)

        try repository.deleteWorkout(saved)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<WorkoutSession>()), 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<IndexedWorkoutSet>()), 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<IndexedSession>()), 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<ExerciseSummary>()), 0)
        XCTAssertEqual(try WorkoutSetIndex.mismatches(in: context), [])

        let source = try memoryStore()
        for workout in try SyntheticHistory.sessions(30) { source.mainContext.insert(workout) }
        try source.mainContext.save()
        let suite = "set-table-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let bytes = try JSONEncoder().encode(TrainingBackup(source.mainContext, defaults: defaults))
        let backup = try JSONDecoder().decode(TrainingBackup.self, from: bytes)
        XCTAssertEqual(try backup.merge(into: context, defaults: defaults), 30)
        XCTAssertEqual(try WorkoutSetIndex.mismatches(in: context), [])

        let rows = try context.fetchCount(FetchDescriptor<IndexedWorkoutSet>())
        let summaries = try context.fetchCount(FetchDescriptor<ExerciseSummary>())
        XCTAssertGreaterThan(rows, 0)
        try TrainingRepository.rebuildSetTable(store)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<IndexedWorkoutSet>()), rows)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<ExerciseSummary>()), summaries)
        XCTAssertEqual(try WorkoutSetIndex.mismatches(in: context), [])
    }

    @MainActor
    func testSetTableHistoryMatchesFullDecode() throws {
        let store = try memoryStore()
        let context = store.mainContext
        let sessions = try SyntheticHistory.sessions(120)
        for session in sessions { context.insert(session) }
        try context.save()
        try WorkoutSetIndex.backfill(store)
        XCTAssertEqual(try WorkoutSetIndex.mismatches(in: context), [])
        for lift in SyntheticHistory.lifts {
            let key = ExerciseCatalogue.key(lift.name, id: lift.id)
            let expected = StrengthPoint.history(sessions, exercise: lift.name, metric: lift.mode, exerciseKey: key)
            let actual = try SetTable.strengthHistory(key, mode: lift.mode, in: context)
            XCTAssertFalse(actual.isEmpty, lift.name)
            XCTAssertEqual(actual.map(\.id), expected.map(\.id), lift.name)
            XCTAssertEqual(actual.map(\.date), expected.map(\.date), lift.name)
            XCTAssertEqual(actual.map(\.weight), expected.map(\.weight), lift.name)
            XCTAssertEqual(actual.map(\.reps), expected.map(\.reps), lift.name)
            XCTAssertEqual(actual.map(\.volume), expected.map(\.volume), lift.name)
            XCTAssertEqual(actual.map(\.estimatedMax), expected.map(\.estimatedMax), lift.name)
        }
        let cutoff = sessions[60].startedAt
        let recent = try SetTable.strengthHistory("bench-press", mode: .load, since: cutoff, in: context)
        XCTAssertEqual(recent.first?.date, cutoff)
        XCTAssertEqual(recent.count, 60)
    }

    @MainActor
    func testSummaryRowsMatchStrengthHistoryForEveryMode() throws {
        let store = try memoryStore()
        let context = store.mainContext
        let sessions = try SyntheticHistory.sessions(90)
        for session in sessions { context.insert(session) }
        try context.save()
        try WorkoutSetIndex.backfill(store)
        for lift in SyntheticHistory.lifts {
            let key = ExerciseCatalogue.key(lift.name, id: lift.id)
            let expected = StrengthPoint.history(sessions, exercise: lift.name, metric: lift.mode, exerciseKey: key)
            let rows = try SummaryTable.rows(key, mode: lift.mode, in: context)
            XCTAssertFalse(rows.isEmpty, lift.name)
            XCTAssertEqual(rows.map(\.sessionID), expected.map(\.id), lift.name)
            XCTAssertEqual(rows.map(\.startedAt), expected.map(\.date), lift.name)
            XCTAssertEqual(rows.map(\.weight), expected.map(\.weight), lift.name)
            XCTAssertEqual(rows.map(\.reps), expected.map(\.reps), lift.name)
            XCTAssertEqual(rows.map(\.volume), expected.map(\.volume), lift.name)
            XCTAssertEqual(rows.map(\.estimatedMax), expected.map(\.estimatedMax), lift.name)
            XCTAssertEqual(rows.map(\.setCount), expected.map(\.sets.count), lift.name)
        }
    }

    @MainActor
    func testDayHistoryFromSetTableMatchesFullDecode() throws {
        let store = try memoryStore()
        let context = store.mainContext
        let sessions = try SyntheticHistory.sessions(60)
        for session in sessions { context.insert(session) }
        try context.save()
        try WorkoutSetIndex.backfill(store)
        let exercises = SyntheticHistory.lifts.map { WorkoutExercise(name: $0.name, catalogueID: $0.id, metric: $0.mode) }
        let expected = ProgrammeEntry.dayHistory(for: exercises, sessions: sessions)
        let actual = try DayHistory.load(for: exercises, in: context)
        let quick = try DayHistory.load(for: exercises, in: context, limit: DayHistory.firstViewLimit)
        func sets(_ rows: [LoggedSet]?) -> [String] {
            (rows ?? []).map { "\($0.kilograms.map { String($0) } ?? "-")x\($0.reps) \($0.kind.rawValue) \($0.completedAt?.timeIntervalSince1970 ?? 0)" }
        }
        func last(_ rows: [Int: LoggedSet]?) -> [Int: String] {
            (rows ?? [:]).mapValues { "\($0.kilograms.map { String($0) } ?? "-")x\($0.reps)" }
        }
        for exercise in exercises {
            let e = expected[exercise.key]?[exercise.mode]
            let a = actual[exercise.key]?[exercise.mode]
            let q = quick[exercise.key]?[exercise.mode]
            XCTAssertNotNil(e, exercise.name)
            XCTAssertNotNil(a, exercise.name)
            XCTAssertEqual(sets(a?.previous), sets(e?.previous), exercise.name)
            XCTAssertEqual(last(a?.comparisons.last), last(e?.comparisons.last), exercise.name)
            XCTAssertEqual(a?.comparisons.bestAtLoad ?? [:], e?.comparisons.bestAtLoad ?? [:], exercise.name)
            XCTAssertEqual(a?.comparisons.lastAtLoad ?? [:], e?.comparisons.lastAtLoad ?? [:], exercise.name)
            // The quick first read must already show the right last time and previous sets.
            XCTAssertEqual(sets(q?.previous), sets(e?.previous), exercise.name + " quick")
            XCTAssertEqual(last(q?.comparisons.last), last(e?.comparisons.last), exercise.name + " quick")
        }
    }

    func testOldUpgradeCopiesAreRemovedOnceTheNewVersionHasSettledIn() throws {
        let fm = FileManager.default
        let day: TimeInterval = 86_400
        let start = Date(timeIntervalSince1970: 1_800_000_000)

        let url = directory.appendingPathComponent("default.store")
        try Data("database".utf8).write(to: url)
        let folder = StoreCheckpoint.directory(for: url)
        let original = folder.appendingPathComponent("original")
        let recovery = folder.appendingPathComponent("before-recovery-test")
        try fm.createDirectory(at: original, withIntermediateDirectories: true)
        try fm.createDirectory(at: recovery, withIntermediateDirectories: true)
        try Data("copy".utf8).write(to: original.appendingPathComponent(url.lastPathComponent))
        try StoreCheckpoint.markOpened(url)
        let older = directory.appendingPathComponent(".default.store-upgrade-v7")
        try fm.createDirectory(at: older, withIntermediateDirectories: true)

        for minute in 0..<5 { try StoreCheckpoint.recordOpen(url, now: start.addingTimeInterval(Double(minute) * 60)) }
        XCTAssertTrue(fm.fileExists(atPath: original.path), "Five opens in one day is too soon")
        XCTAssertFalse(fm.fileExists(atPath: older.path))
        try StoreCheckpoint.recordOpen(url, now: start.addingTimeInterval(7 * day))
        XCTAssertFalse(fm.fileExists(atPath: original.path))
        XCTAssertFalse(fm.fileExists(atPath: recovery.path))
        XCTAssertFalse(StoreCheckpoint.isFirstOpen(url))

        let quiet = directory.appendingPathComponent("quiet.store")
        try Data("database".utf8).write(to: quiet)
        let quietOriginal = StoreCheckpoint.directory(for: quiet).appendingPathComponent("original")
        try fm.createDirectory(at: quietOriginal, withIntermediateDirectories: true)
        try StoreCheckpoint.recordOpen(quiet, now: start)
        try StoreCheckpoint.recordOpen(quiet, now: start.addingTimeInterval(29 * day))
        XCTAssertTrue(fm.fileExists(atPath: quietOriginal.path))
        try StoreCheckpoint.recordOpen(quiet, now: start.addingTimeInterval(30 * day))
        XCTAssertFalse(fm.fileExists(atPath: quietOriginal.path))
    }

    /// Prints how long the tables take to build and read compared with decoding every
    /// workout, on a real database file. Each read uses a fresh context, as a screen opening
    /// for the first time would.
    @MainActor
    func testSpeedWithSyntheticHistories() throws {
        let schema = TrainingStore.currentSchema
        for count in [100, 1_000, 2_000] {
            try autoreleasepool { () throws -> Void in
                let url = directory.appendingPathComponent("speed-\(count).store")
                let store = try ModelContainer(for: schema, configurations: [
                    ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
                ])
                let writer = ModelContext(store)
                writer.autosaveEnabled = false
                for session in try SyntheticHistory.sessions(count) { writer.insert(session) }
                try writer.save()

                let build = try seconds { try WorkoutSetIndex.backfill(store) }
                var expected: [StrengthPoint] = []
                let decode = try seconds {
                    let reader = ModelContext(store)
                    let sessions = try reader.fetch(FetchDescriptor<WorkoutSession>())
                    expected = StrengthPoint.history(sessions, exercise: "Barbell Bench Press", exerciseKey: "bench-press")
                }
                var lifetime: [ExerciseSummary] = []
                let summary = try seconds {
                    let reader = ModelContext(store)
                    lifetime = try SummaryTable.rows("bench-press", mode: .load, in: reader)
                }
                let exercises = SyntheticHistory.lifts.map { WorkoutExercise(name: $0.name, catalogueID: $0.id, metric: $0.mode) }
                var dayHistory = 0
                let day = try seconds {
                    let reader = ModelContext(store)
                    dayHistory = try DayHistory.load(for: exercises, in: reader).count
                }
                var firstView = 0
                let quick = try seconds {
                    let reader = ModelContext(store)
                    firstView = try DayHistory.load(for: exercises, in: reader, limit: DayHistory.firstViewLimit).count
                }
                // The slowest case for opening weights: an exercise this day has never logged.
                let opening = try seconds {
                    let reader = ModelContext(store)
                    _ = try SessionEntry.lastLogged([UUID(): .load], planID: UUID(), excluding: UUID(), in: reader)
                }
                // The slowest case Home used to have: days that were never logged.
                let days = Set((0..<6).map { _ in UUID() })
                let home = try seconds {
                    let reader = ModelContext(store)
                    _ = try HomeSummary.load(planIDs: days, in: reader)
                }
                let cutoff = SyntheticHistory.start.addingTimeInterval(Double(max(0, count - 45)) * 172_800)
                var recent: [StrengthPoint] = []
                let recentTable = try seconds {
                    let reader = ModelContext(store)
                    recent = try SetTable.strengthHistory("bench-press", mode: .load, since: cutoff, in: reader)
                }
                XCTAssertEqual(lifetime.count, expected.count)
                XCTAssertEqual(lifetime.count, count)
                XCTAssertEqual(dayHistory, SyntheticHistory.lifts.count)
                XCTAssertEqual(firstView, SyntheticHistory.lifts.count)
                XCTAssertEqual(recent.count, min(45, count))
                print(String(format: "SPEED workouts=%d buildTables=%.3fs benchLifetimeFullDecode=%.4fs benchLifetimeSummary=%.4fs dayOpen5Lifts=%.4fs dayBestsBackground=%.4fs dayOpeningWeights=%.4fs bench90DaysSetTable=%.4fs homeSixUnloggedDays=%.4fs",
                             count, build, decode, summary, quick, day, opening, recentTable, home))
            }
        }
    }
}
