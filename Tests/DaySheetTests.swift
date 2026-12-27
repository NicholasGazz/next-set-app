import XCTest
import SwiftData
@testable import TrainingLog

/// The logging screen that saves each set: ticks, corrections, deletions, and exercises for one day.
final class DaySheetTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite = ""
    private var store: ModelContainer!

    override func setUpWithError() throws {
        suite = "DaySheetTests." + UUID().uuidString
        defaults = UserDefaults(suiteName: suite)
        let schema = TrainingStore.currentSchema
        store = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suite)
        store = nil
    }

    @MainActor private func makePlan(_ title: String = "Push A") throws -> TrainingPlan {
        let plan = try TrainingPlan(title: title, programme: "PPL", weekday: 0, items: [
            PlanMovement(name: "Barbell Bench Press", sets: 3, lower: 6, upper: 10, weight: "97.5", catalogueID: "bench-press"),
            PlanMovement(name: "Dips", sets: 2, metric: .bodyweight)
        ])
        store.mainContext.insert(plan)
        try store.mainContext.save()
        return plan
    }

    @MainActor private func open(_ plan: TrainingPlan) throws -> DaySheet {
        try DaySheet.load(plan, defaults: defaults, in: store.mainContext)
    }

    /// Types a set in and ticks it, as the screen does.
    @MainActor private func tick(_ sheet: inout DaySheet, _ plan: TrainingPlan, card: Int, row: Int, kg: String? = nil,
                                 reps: String, at date: Date = .now) throws {
        let id = sheet.cards[card].rows[row].id
        sheet.edit(id) { set in
            if let kg { set.weight = kg }
            set.reps = reps
        }
        let workout = try TrainingRepository(context: store.mainContext)
            .saveSets(sheet.entries([id]), plan: plan, sessionID: sheet.sessionID, startedAt: date, now: date)
        sheet.workoutDate = workout.startedAt
        sheet.markSaved([id], at: date)
        try sheet.store(for: plan.id, defaults: defaults)
        XCTAssertEqual(try WorkoutSetIndex.mismatches(in: store.mainContext), [])
    }

    @MainActor private func workouts() throws -> [WorkoutSession] {
        try store.mainContext.fetch(FetchDescriptor<WorkoutSession>())
    }

    @MainActor
    func testHomeShowsTheDayAsTheLoggingScreenOpensIt() throws {
        let lines = try UpNextLine.load(makePlan(), in: store.mainContext)
        XCTAssertEqual(lines.map(\.name), ["Barbell Bench Press", "Dips"])
        XCTAssertEqual(lines[0].prescription, "3 × 6–10")
        XCTAssertEqual(lines[0].weight, "97.5 kg")
        XCTAssertNil(lines[1].weight)
    }

    @MainActor
    func testEachTickSavesIntoOneWorkoutAndReopens() throws {
        let plan = try makePlan()
        var sheet = try open(plan)
        XCTAssertEqual(sheet.cards.map(\.rows.count), [3, 2])
        XCTAssertEqual(sheet.cards[0].rows[0].set.weight, "97.5")
        let start = Date.now.addingTimeInterval(-60)
        try tick(&sheet, plan, card: 0, row: 1, kg: "100", reps: "8", at: start)
        try tick(&sheet, plan, card: 0, row: 0, kg: "100", reps: "9", at: start.addingTimeInterval(30))

        let workout = try XCTUnwrap(workouts().first)
        XCTAssertEqual(try workouts().count, 1)
        XCTAssertEqual(workout.startedAt, start)
        XCTAssertEqual(workout.finishedAt, start.addingTimeInterval(30))
        XCTAssertEqual(try workout.exercises().first?.sets.map(\.summary), ["100 kg × 9", "100 kg × 8"], "Sets keep row order")

        // Saving the same set twice changes nothing.
        try TrainingRepository(context: store.mainContext).saveSets(
            sheet.entries([sheet.cards[0].rows[0].id]), plan: plan, sessionID: sheet.sessionID, startedAt: start)
        XCTAssertEqual(try workout.exercises().flatMap(\.sets).count, 2)

        // A weight and reps typed in another row wait in the draft, beside the saved sets.
        let waiting = sheet.cards[0].rows[2].id
        sheet.edit(waiting) { $0.weight = "95"; $0.reps = "7" }
        try sheet.store(for: plan.id, defaults: defaults)
        let reopened = try open(plan)
        XCTAssertEqual(reopened.sessionID, sheet.sessionID)
        XCTAssertEqual(reopened.cards[0].rows.map(\.saved), [true, true, false])
        XCTAssertEqual(reopened.waiting.map(\.set.summary), ["95 kg × 7"])
        XCTAssertEqual(reopened.newPlannedWeight(for: reopened.cards[0]), 100)
    }

    @MainActor
    func testASavedSetIsNeverBroughtBackByTheDraft() throws {
        let plan = try makePlan()
        var sheet = try open(plan)
        let id = sheet.cards[0].rows[0].id
        sheet.edit(id) { $0.reps = "8" }
        // The app closes after saving and before the draft is cleared.
        try sheet.store(for: plan.id, defaults: defaults)
        try TrainingRepository(context: store.mainContext).saveSets(sheet.entries([id]), plan: plan,
                                                                    sessionID: sheet.sessionID, startedAt: .now)
        let reopened = try open(plan)
        XCTAssertEqual(reopened.rows.filter(\.saved).map(\.id), [id])
        XCTAssertTrue(reopened.waiting.isEmpty)
        XCTAssertEqual(reopened.cards[0].rows.count, 3)
    }

    @MainActor
    func testCorrectingDeletingAndUndo() throws {
        let plan = try makePlan()
        let repository = TrainingRepository(context: store.mainContext)
        var sheet = try open(plan)
        try tick(&sheet, plan, card: 0, row: 0, reps: "8")
        let saved = sheet.cards[0].rows[0]

        var corrected = saved.set
        corrected.reps = "9"
        corrected.completedAt = nil
        try repository.correctSet(corrected, in: sheet.sessionID)
        let set = try XCTUnwrap(workouts().first?.exercises().first?.sets.first)
        XCTAssertEqual(set.reps, "9")
        XCTAssertEqual(set.completedAt, saved.set.completedAt, "A correction keeps the time")
        XCTAssertEqual(set.programmeSetIndex, 0)
        XCTAssertEqual(try WorkoutSetIndex.mismatches(in: store.mainContext), [])

        // Deleting the only set removes the workout, and undo brings all of it back.
        let copy = WorkoutCopy(try XCTUnwrap(workouts().first))
        try repository.deleteSet(saved.id, in: sheet.sessionID)
        XCTAssertTrue(try workouts().isEmpty)
        XCTAssertNil(try DayLog.latest(plan.id, in: store.mainContext))
        XCTAssertEqual(try WorkoutSetIndex.mismatches(in: store.mainContext), [])
        sheet.removeRow(saved.id)
        XCTAssertEqual(sheet.cards[0].rows.count, 3)
        XCTAssertNotEqual(sheet.cards[0].rows[0].id, saved.id)
        XCTAssertEqual(sheet.cards[0].rows[0].set.reps, "")
        try sheet.store(for: plan.id, defaults: defaults)
        XCTAssertTrue(try open(plan).rows.allSatisfy { !$0.saved && $0.set.reps.isEmpty })

        try repository.undo(workout: copy, plan: plan, movements: nil)
        XCTAssertEqual(try workouts().first?.exercises().first?.sets.map(\.reps), ["9"])
        XCTAssertEqual(try workouts().first?.id, copy.id)
        XCTAssertEqual(try WorkoutSetIndex.mismatches(in: store.mainContext), [])
    }

    @MainActor
    func testExtraSetsLastForOneWorkout() throws {
        let plan = try makePlan()
        var sheet = try open(plan)
        let extra = try XCTUnwrap(sheet.addRow(to: sheet.cards[0].id))
        try sheet.store(for: plan.id, defaults: defaults)
        XCTAssertEqual(try open(plan).cards[0].rows.count, 4, "An empty extra set is still there today")
        let i = try XCTUnwrap(sheet.cards[0].rows.firstIndex { $0.id == extra })
        try tick(&sheet, plan, card: 0, row: i, kg: "80", reps: "12")
        XCTAssertEqual(sheet.cards[0].rows[i].slot, 3)
        XCTAssertEqual(try open(plan).cards[0].rows.map(\.saved), [false, false, false, true])
        sheet.removeRow(extra)
        XCTAssertEqual(sheet.cards[0].rows.count, 3, "An extra set leaves no empty row")
        XCTAssertEqual(try plan.items().first?.sets, 3)

        // An empty extra set from an earlier day is gone.
        var old = try open(plan)
        old.addRow(to: old.cards[1].id)
        try old.store(for: plan.id, now: .now.addingTimeInterval(-3 * 86_400), defaults: defaults)
        XCTAssertEqual(try open(plan).cards[1].rows.count, 2)
    }

    func testAnExtraSetDoesNotDecideTheNextWeight() {
        var exercise = WorkoutExercise(name: "Bench", targetSets: 3, lowerReps: 8, upperReps: 12)
        exercise.rule = ProgressionRule(method: .double)
        var sets = (0..<3).map { LoggedSet(weight: "80", reps: "12", completedAt: .now, programmeSetIndex: $0) }
        sets.append(LoggedSet(weight: "60", reps: "15", completedAt: .now, programmeSetIndex: 3))
        XCTAssertEqual(Progression.suggestion(for: exercise, previous: sets)?.kg, 82.5)
    }

    @MainActor
    func testSwappingForTodayKeepsSavedSetsAndTheProgram() throws {
        let plan = try makePlan()
        let before = plan.movements
        var sheet = try open(plan)
        try tick(&sheet, plan, card: 0, row: 0, reps: "9")
        let bench = sheet.cards[0].id
        _ = try XCTUnwrap(sheet.swap(bench, for: "Leg Press", entry: nil))
        try sheet.store(for: plan.id, defaults: defaults)

        sheet = try open(plan)
        XCTAssertEqual(sheet.cards.map(\.movement.name), ["Barbell Bench Press", "Leg Press", "Dips"])
        XCTAssertTrue(sheet.cards[0].ended)
        XCTAssertEqual(sheet.cards[0].rows.map(\.set.summary), ["97.5 kg × 9"])
        XCTAssertEqual(sheet.cards[1].rows.count, 2, "It takes the sets that were left")
        XCTAssertEqual(sheet.cards[1].movement.upperReps, 10)
        XCTAssertEqual(sheet.cards[1].origin, "In place of Barbell Bench Press · today only")
        XCTAssertEqual(plan.movements, before)

        // Once a set is saved it no longer depends on the draft.
        try tick(&sheet, plan, card: 1, row: 0, kg: "120", reps: "10")
        DayEntryDraft.clear(plan.id, defaults: defaults)
        sheet = try open(plan)
        XCTAssertEqual(sheet.cards.map(\.movement.name), ["Barbell Bench Press", "Leg Press", "Dips"])
        XCTAssertEqual(sheet.cards[1].rows.map(\.saved), [true, false])

        // Choosing the program later puts it in the same place, with the planned number of sets.
        let items = sheet.programDay(including: sheet.cards[1].movement)
        XCTAssertEqual(items.map(\.name), ["Leg Press", "Dips"])
        XCTAssertEqual(items[0].sets, 3)
        try TrainingRepository(context: store.mainContext).changeProgram(plan, to: items)
        sheet = try open(plan)
        XCTAssertEqual(sheet.cards.map(\.movement.name), ["Barbell Bench Press", "Leg Press", "Dips"])
        XCTAssertTrue(sheet.cards[1].inProgram)
        XCTAssertEqual(sheet.cards[1].rows.count, 2, "Today still has the sets that were left")
    }

    @MainActor
    func testSwappingTwiceAndGoingBack() throws {
        let plan = try makePlan()
        var sheet = try open(plan)
        _ = sheet.swap(sheet.cards[0].id, for: "Leg Press", entry: nil)
        try sheet.store(for: plan.id, defaults: defaults)
        sheet = try open(plan)
        XCTAssertEqual(sheet.cards.map(\.movement.name), ["Leg Press", "Dips"])

        // Nothing was done on the first swap, so the second replaces it.
        _ = sheet.swap(sheet.cards[0].id, for: "Floor Press", entry: nil)
        try sheet.store(for: plan.id, defaults: defaults)
        sheet = try open(plan)
        XCTAssertEqual(sheet.cards.map(\.movement.name), ["Floor Press", "Dips"])
        XCTAssertEqual(sheet.cards[0].movement.replacesName, "Barbell Bench Press")

        sheet.removeExercise(sheet.cards[0].id)
        try sheet.store(for: plan.id, defaults: defaults)
        XCTAssertEqual(try open(plan).cards.map(\.movement.name), ["Barbell Bench Press", "Dips"])
        XCTAssertNil(DayEntryDraft.read(for: plan.id, defaults: defaults))
    }

    @MainActor
    func testExercisesForOneDaySurviveABackup() throws {
        let plan = try makePlan()
        var sheet = try open(plan)
        try tick(&sheet, plan, card: 0, row: 0, reps: "9")
        _ = sheet.swap(sheet.cards[0].id, for: "Leg Press", entry: nil)
        try sheet.store(for: plan.id, defaults: defaults)
        sheet = try open(plan)
        try tick(&sheet, plan, card: 1, row: 0, kg: "120", reps: "10")
        _ = sheet.add("Face Pull", entry: nil, planID: plan.id)
        try sheet.store(for: plan.id, defaults: defaults)
        sheet = try open(plan)
        try tick(&sheet, plan, card: 3, row: 0, kg: "20", reps: "15")

        let work = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }
        let file = try BackupArchive.export(from: store, into: work, passphrase: nil)
        let schema = TrainingStore.currentSchema
        let empty = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        _ = try BackupArchive.restore(file, to: empty, passphrase: nil, preferences: false, directory: work)

        let context = ModelContext(empty)
        let restored = try XCTUnwrap(context.fetch(FetchDescriptor<WorkoutSession>()).first).exercises()
        XCTAssertEqual(restored.map(\.name), ["Barbell Bench Press", "Leg Press", "Face Pull"])
        XCTAssertEqual(restored.flatMap(\.sets).map(\.summary), ["97.5 kg × 9", "120 kg × 10", "20 kg × 15"])
        XCTAssertEqual(restored.map(\.replacesName), [nil, "Barbell Bench Press", nil])
        XCTAssertEqual(restored.last?.addedForDay, true)
        XCTAssertEqual(try WorkoutSetIndex.mismatches(in: context), [])
    }

    @MainActor
    func testAddedExerciseIsOnlyThereToday() throws {
        let plan = try makePlan()
        var sheet = try open(plan)
        _ = sheet.add("Face Pull", entry: nil, planID: plan.id)
        try sheet.store(for: plan.id, defaults: defaults)
        sheet = try open(plan)
        XCTAssertEqual(sheet.cards.last?.movement.name, "Face Pull")
        XCTAssertEqual(sheet.cards.last?.origin, "Added · today only")
        XCTAssertEqual(sheet.programDay(including: sheet.cards[2].movement).map(\.name),
                       ["Barbell Bench Press", "Dips", "Face Pull"])
        // By a later day an exercise that was never done is gone.
        try sheet.store(for: plan.id, now: .now.addingTimeInterval(-2 * 86_400), defaults: defaults)
        XCTAssertEqual(try open(plan).cards.count, 2)
        XCTAssertEqual(try plan.items().count, 2)
    }

    @MainActor
    func testLastTimeAndSuggestionsComeFromTheSameDay() throws {
        let heavy = try makePlan("Push A"), light = try makePlan("Push B")
        let new = try makePlan("Push C")
        func log(_ plan: TrainingPlan, _ kg: String, _ reps: String, daysAgo: Double) throws {
            var entries = try plan.session().exercises()
            for i in entries[0].sets.indices {
                entries[0].sets[i].weight = kg
                entries[0].sets[i].reps = reps
            }
            let date = Date.now.addingTimeInterval(-daysAgo * 86_400)
            try TrainingRepository(context: store.mainContext).saveDay(entries, plan: plan, sessionID: UUID(), startedAt: date, now: date)
        }
        try log(heavy, "100", "10", daysAgo: 7)
        try log(light, "80", "8", daysAgo: 3)

        for (plan, last, next) in [(heavy, "100 kg × 10", 102.5), (light, "80 kg × 8", 80.0), (new, "80 kg × 8", 80.0)] {
            let sheet = try open(plan)
            let card = sheet.cards[0]
            XCTAssertEqual(sheet.history[card.id]?.last[0]?.summary, last, plan.title)
            XCTAssertEqual(Progression.suggestion(for: card.movement, previous: sheet.previous[card.id] ?? [])?.kg, next, plan.title)
            XCTAssertEqual(sheet.history[card.id]?.bestAtLoad[0], [100: 10, 80: 8], "Best covers every day")
        }
        XCTAssertEqual(try open(heavy).cards[0].rows[0].set.weight, "100")
        XCTAssertEqual(try open(light).cards[0].rows[0].set.weight, "80")
        // The target follows the same day too. A weight never lifted on it uses the other day's.
        try log(light, "100", "5", daysAgo: 1)
        let sheet = try open(heavy)
        XCTAssertEqual(sheet.history[sheet.cards[0].id]?.lastAtLoad[0], [100: 10, 80: 8])
    }

    @MainActor
    func testALongStreakIsCountedInFull() throws {
        let context = store.mainContext
        let calendar = TrainingWeek.calendar
        let thisWeek = try XCTUnwrap(calendar.dateInterval(of: .weekOfYear, for: .now)).start
        for week in 1...130 where week != 121 {
            let session = WorkoutSession()
            session.startedAt = try XCTUnwrap(calendar.date(byAdding: .weekOfYear, value: -week, to: thisWeek)).addingTimeInterval(40_000)
            session.finishedAt = session.startedAt
            context.insert(session)
            context.insert(IndexedSession(session))
        }
        try context.save()
        XCTAssertEqual(try HomeSummary.streak(from: thisWeek, calendar: calendar, in: context), 120)
    }

    func testOldTrackerSettingDefaultsToOff() throws {
        let old = try JSONDecoder().decode(CustomSettings.self, from: Data(#"{"restSeconds":90,"showRIR":true}"#.utf8))
        XCTAssertFalse(old.oldTracker)
        XCTAssertTrue(old.showRIR)
        var chosen = CustomSettings()
        chosen.oldTracker = true
        XCTAssertTrue(try JSONDecoder().decode(CustomSettings.self, from: JSONEncoder().encode(chosen)).oldTracker)
    }
}
