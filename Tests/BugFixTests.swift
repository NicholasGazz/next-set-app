import XCTest
import SwiftData
@testable import TrainingLog

/// One test for each problem fixed in 2.1 that can be checked without a screen.
final class BugFixTests: XCTestCase {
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

    /// A day's entries with weight and reps typed in some rows of its first exercise.
    private func entries(_ plan: TrainingPlan, _ rows: [Int: (kg: String, reps: String)]) throws -> [WorkoutExercise] {
        var values = try plan.session().exercises()
        for (row, typed) in rows {
            values[0].sets[row].weight = typed.kg
            values[0].sets[row].reps = typed.reps
        }
        return values
    }

    @MainActor
    func testInterruptedRebuildStartsAgainAtTheNextLaunch() throws {
        let url = directory.appendingPathComponent("default.store")
        try autoreleasepool { () throws -> Void in
            let store = try TrainingStore.open(at: url)
            for workout in try SyntheticHistory.sessions(12) { store.mainContext.insert(workout) }
            try store.mainContext.save()
            try TrainingRepository.rebuildSetTable(store)
            XCTAssertFalse(StoreCheckpoint.isRebuilding(url), "A finished rebuild leaves no marker")
            XCTAssertEqual(try WorkoutSetIndex.mismatches(in: ModelContext(store)), [])

            // The app closes after the old tables are cleared and before they are built again.
            try StoreCheckpoint.markRebuilding(url)
            let context = ModelContext(store)
            try context.delete(model: IndexedWorkoutSet.self)
            try context.delete(model: IndexedSession.self)
            try context.delete(model: ExerciseSummary.self)
            try context.save()
            XCTAssertNotEqual(try WorkoutSetIndex.mismatches(in: ModelContext(store)), [])
        }
        let reopened = try TrainingStore.open(at: url)
        XCTAssertEqual(try reopened.mainContext.fetchCount(FetchDescriptor<IndexedSession>()), 12)
        XCTAssertEqual(try WorkoutSetIndex.mismatches(in: reopened.mainContext), [])
        XCTAssertFalse(StoreCheckpoint.isRebuilding(url))
    }

    @MainActor
    func testSetsOpenAtWhatWasLiftedOnThatDayUntilThePlanChanges() throws {
        let store = try memoryStore()
        let context = store.mainContext
        let bench = PlanMovement(name: "Barbell Bench Press", sets: 3, weight: "80", catalogueID: "bench-press")
        // A copied day keeps the same exercise IDs, so weights have to be matched on the day too.
        let heavy = try TrainingPlan(title: "Push A", programme: "PPL", weekday: 0, items: [bench])
        let light = try TrainingPlan(title: "Push B", programme: "PPL", weekday: 0, items: [bench])
        context.insert(heavy)
        context.insert(light)
        try context.save()
        let start = Date(timeIntervalSince1970: 1_750_000_000)
        func day(_ number: Double) -> Date { start.addingTimeInterval(number * 86_400) }

        func log(_ plan: TrainingPlan, _ weights: [Int: String], on date: Date, copy: Bool = false) throws {
            let values = try entries(plan, weights.mapValues { (kg: $0, reps: "8") })
            try TrainingRepository(context: context).saveDay(values, plan: plan, sessionID: UUID(), startedAt: date,
                                                             now: date, saveLoadsToPlan: copy)
        }
        func opening(_ plan: TrainingPlan) throws -> [String] {
            let item = try XCTUnwrap(plan.items().first)
            let last = try SessionEntry.lastLogged([item.id: .load], planID: plan.id, excluding: UUID(), in: context)
            return (0..<3).map {
                ProgrammeEntry.openingWeight(item, row: $0, lastHere: last[item.id] ?? [:], past: SetHistory())
            }
        }

        XCTAssertEqual(try opening(heavy), ["80", "80", "80"])
        try log(heavy, [0: "82.5", 1: "82.5", 2: "80"], on: day(0))
        XCTAssertEqual(try opening(heavy), ["82.5", "82.5", "80"])
        XCTAssertEqual(try opening(light), ["80", "80", "80"], "The other day keeps its own weights")
        try log(light, [0: "60"], on: day(2))
        XCTAssertEqual(try opening(light), ["60", "60", "60"], "Skipped sets follow the one before")
        XCTAssertEqual(try opening(heavy), ["82.5", "82.5", "80"])

        // Typing a new planned weight wins until the day is logged again.
        var items = try heavy.items()
        items[0].weight = "85"
        try heavy.replaceItems(items, at: day(3))
        XCTAssertEqual(try opening(heavy), ["85", "85", "85"])
        try log(heavy, [0: "85", 1: "82.5"], on: day(4))
        XCTAssertEqual(try opening(heavy), ["85", "82.5", "82.5"])

        // Changing anything else about the exercise isn't a new weight.
        items = try heavy.items()
        items[0].notes = "Pause on the chest"
        try heavy.replaceItems(items, at: day(5))
        XCTAssertEqual(try opening(heavy), ["85", "82.5", "82.5"])

        // Copying loads to the plan updates it without flattening each set's own weight.
        try log(heavy, [0: "90", 1: "85", 2: "80"], on: day(6), copy: true)
        XCTAssertEqual(try heavy.items().first?.weight, "90")
        XCTAssertEqual(try opening(heavy), ["90", "85", "80"])

        // With no planned weight, sets follow the last time on any day. Deload sets follow the plan.
        let past = SetHistory(last: [0: LoggedSet(weight: "70", reps: "8")])
        XCTAssertEqual(ProgrammeEntry.openingWeight(PlanMovement(name: "Row"), row: 0, lastHere: [:], past: past), "70")
        let deload = PlanMovement(name: "Row", weight: "56", deloadPercent: 80)
        let heavier = [0: LoggedSet(weight: "60", reps: "8", completedAt: day(7))]
        XCTAssertEqual(ProgrammeEntry.openingWeight(deload, row: 0, lastHere: heavier, past: past), "56")
        let unplanned = PlanMovement(name: "Row", deloadPercent: 80)
        XCTAssertEqual(ProgrammeEntry.openingWeight(unplanned, row: 1, lastHere: [:], past: past), "56")
    }

    func testFailureSetsCountTowardsTheNextWeight() {
        var exercise = WorkoutExercise(name: "Bench", targetSets: 3, lowerReps: 8, upperReps: 12)
        exercise.rule = ProgressionRule(method: .double)
        var sets = (0..<3).map { _ in LoggedSet(weight: "80", reps: "12", completedAt: .now) }
        sets[2].kind = .failure
        XCTAssertEqual(Progression.suggestion(for: exercise, previous: sets)?.kg, 82.5)
        sets[2].reps = "9"
        XCTAssertEqual(Progression.suggestion(for: exercise, previous: sets)?.kg, 80, "Short of the target, so repeat")
        sets[2].kind = .drop
        XCTAssertNil(Progression.suggestion(for: exercise, previous: sets)?.kg, "A drop set isn't a working set")

        // Nothing is in reserve after failure, so it needs no RIR and holds the weight where it is.
        exercise.rule = ProgressionRule(method: .reserve)
        sets = (0..<3).map { _ in LoggedSet(weight: "80", reps: "10", completedAt: .now, rir: 3) }
        XCTAssertEqual(Progression.suggestion(for: exercise, previous: sets)?.kg, 82.5)
        sets[2].kind = .failure
        sets[2].rir = nil
        XCTAssertEqual(Progression.suggestion(for: exercise, previous: sets)?.kg, 80)
        sets[1].rir = nil
        XCTAssertNil(Progression.suggestion(for: exercise, previous: sets)?.kg)
    }

    @MainActor
    func testLastTimeStaysTheEarlierWorkoutAfterAPartialSave() throws {
        let store = try memoryStore()
        let context = store.mainContext
        let repository = TrainingRepository(context: context)
        let plan = try TrainingPlan(title: "Push", programme: "PPL", weekday: 0, items: [
            PlanMovement(name: "Barbell Bench Press", sets: 3, catalogueID: "bench-press")
        ])
        context.insert(plan)
        try context.save()
        let item = try XCTUnwrap(plan.items().first)
        let earlier = Date(timeIntervalSince1970: 1_750_000_000)
        try repository.saveDay(entries(plan, [0: ("80", "8"), 1: ("80", "8"), 2: ("80", "7")]), plan: plan,
                               sessionID: UUID(), startedAt: earlier, now: earlier)
        let today = earlier.addingTimeInterval(7 * 86_400)
        let id = UUID()
        try repository.saveDay(entries(plan, [0: ("82.5", "8"), 1: ("82.5", "6")]), plan: plan,
                               sessionID: id, startedAt: today, now: today)

        let exercises = try plan.session().exercises()
        for limit in [nil, DayHistory.firstViewLimit] {
            let history = try DayHistory.load(for: exercises, in: context, limit: limit, excluding: id)
            let bench = try XCTUnwrap(history["bench-press"]?[.load])
            XCTAssertEqual(bench.comparisons.last[0]?.summary, "80 kg × 8")
            XCTAssertEqual(bench.comparisons.bestAtLoad[0], [80: 8])
            XCTAssertEqual(bench.previous.map(\.reps), ["8", "8", "7"])
        }
        // Once that workout is over, the next one compares with it.
        let next = try DayHistory.load(for: exercises, in: context, excluding: UUID())
        XCTAssertEqual(next["bench-press"]?[.load]?.comparisons.last[0]?.summary, "82.5 kg × 8")

        // The saved sets come back in their own rows, including a second one in the same row.
        let workout = try repository.saveDay(entries(plan, [0: ("60", "15")]), plan: plan,
                                             sessionID: id, startedAt: today, now: today.addingTimeInterval(600))
        let saved = try XCTUnwrap(SessionEntry.saved(in: workout, planID: plan.id)[item.id])
        XCTAssertEqual(saved.sets[0]?.map(\.summary), ["82.5 kg × 8", "60 kg × 15"])
        XCTAssertEqual(saved.sets[1]?.map(\.summary), ["82.5 kg × 6"])
        XCTAssertNil(saved.sets[2])
        XCTAssertTrue(try SessionEntry.saved(in: workout, planID: UUID()).isEmpty)
    }

    func testSavedSetsLeaveTheirRowsReadyAndOtherRowsAlone() {
        var entry = WorkoutExercise(name: "Bench", sets: [
            LoggedSet(weight: "85", reps: "8", kind: .failure, rir: 0), LoggedSet(weight: "70")
        ], notes: "Felt strong")
        let waiting = entry.sets[1]
        let firstID = entry.sets[0].id
        var saved = SavedExercise()
        saved.take(from: &entry, planNote: "Pause on the chest")
        XCTAssertEqual(saved.sets[0]?.map(\.summary), ["85 kg × 8"])
        XCTAssertNil(saved.sets[1])
        XCTAssertEqual(saved.notes, ["Felt strong"])
        XCTAssertEqual(entry.notes, "Pause on the chest")
        XCTAssertEqual(entry.sets[0].weight, "85")
        XCTAssertEqual(entry.sets[0].reps, "")
        XCTAssertEqual(entry.sets[0].kind, .working)
        XCTAssertNotEqual(entry.sets[0].id, firstID, "Another set here must not look like the saved one")
        XCTAssertEqual(entry.sets[1], waiting)

        // With nothing typed there is nothing to take, so a note being written is left alone.
        entry.notes = "Still writing"
        saved.take(from: &entry, planNote: "Pause on the chest")
        XCTAssertEqual(entry.notes, "Still writing")
        XCTAssertEqual(saved.sets[0]?.count, 1)
    }

    @MainActor
    func testAssistanceIsNotCountedAsWeightLifted() throws {
        let store = try memoryStore()
        let context = store.mainContext
        let now = Date.now
        func set(_ kg: String, _ reps: String, _ mode: ExerciseMetric) -> LoggedSet {
            LoggedSet(weight: kg, reps: reps, completedAt: now, metric: mode)
        }
        let pullUp = WorkoutExercise(name: "Pull-up", sets: [set("30", "10", .assisted), set("20", "6", .assisted),
                                                             set("20", "8", .assisted)], metric: .assisted)
        let bench = WorkoutExercise(name: "Bench", sets: [set("100", "6", .load), set("100", "5", .load)])
        let workout = WorkoutSession()
        workout.startedAt = now
        workout.finishedAt = now
        try workout.replaceExercises([pullUp, bench])
        context.insert(workout)
        try WorkoutSetIndex.update(workout, in: context)
        try context.save()

        let summary = try HomeSummary.load(planIDs: [], in: context, now: now)
        XCTAssertEqual(summary.weekVolume, 1_100)
        XCTAssertEqual(summary.weekSets, 5)
        XCTAssertEqual(HomeSummary.topSet([pullUp]), "Pull-up 20 kg assisted × 8")
        XCTAssertEqual(HomeSummary.topSet([bench]), "Bench 100 kg × 6")
    }

    func testPercentageLoadsUseTheChosenFormula() {
        var exercise = WorkoutExercise(name: "Bench")
        exercise.rule = ProgressionRule(method: .percentage, increment: 0.5, percent: 100)
        let sets = [LoggedSet(weight: "100", reps: "5", completedAt: .now)]
        func load(_ formula: OneRMFormula) -> Double? {
            Progression.suggestion(for: exercise, previous: sets, formula: formula)?.kg
        }
        XCTAssertEqual(load(.epley), 116.5)
        XCTAssertEqual(load(.brzycki), 112.5)
        XCTAssertEqual(load(.average), 114.5)
    }

    func testCopiedAndScaledWeightsAreTidy() throws {
        XCTAssertEqual(ProgrammeEntry.scaledLoad(59, percent: 70), "41.3")
        XCTAssertEqual(ProgrammeEntry.scaledLoad(80, percent: 80, increment: 2.5), "65")
        XCTAssertEqual(LoggedSet(weight: "80.0", reps: "8").summary, "80 kg × 8")
        XCTAssertEqual(LoggedSet(weight: "82,5", reps: "8").summary, "82.5 kg × 8")
        // Plans saved by earlier versions hold "80.0".
        let plan = try TrainingPlan(title: "Push", programme: "", weekday: 0, items: [PlanMovement(name: "Bench", weight: "80.0")])
        XCTAssertEqual(try plan.items().first?.weight, "80")
    }

    /// A weight changed days ago used to give the next workout that day's date.
    func testChangingAWeightDoesNotStartAWorkout() throws {
        let suite = "draft-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let day = UUID(), movement = UUID(), workout = UUID()
        let earlier = Date(timeIntervalSince1970: 1_750_000_000)
        var entry = WorkoutExercise(name: "Bench", sets: [LoggedSet(weight: "82.5")], notes: "Slow")
        func stored(_ date: Date) throws -> DayEntryDraft {
            try DayEntryDraft(movements: [movement: entry], saveLoads: false, sessionID: workout,
                              startedAt: date).store(for: day, defaults: defaults)
            return try XCTUnwrap(DayEntryDraft.read(for: day, defaults: defaults))
        }
        let weightOnly = try stored(earlier)
        XCTAssertNil(weightOnly.startedAt)
        XCTAssertNil(weightOnly.sessionID)
        XCTAssertEqual(weightOnly.movements[movement], entry, "The weight and note are still there")
        let madeToday = try stored(.now)
        XCTAssertNil(madeToday.startedAt)
        XCTAssertEqual(madeToday.sessionID, workout, "A separate workout started today stays separate")
        entry.sets[0].reps = "8"
        let typed = try stored(earlier)
        XCTAssertEqual(typed.startedAt, earlier)
        XCTAssertEqual(typed.sessionID, workout)
    }
}
