import XCTest
import SwiftData
@testable import TrainingLog

/// A set heavier than the 1RM raises it, and the 1RM follows the set from then on.
@MainActor
final class RaisedMaxTests: XCTestCase {
    private var context: ModelContext!
    private var plan: TrainingPlan!
    private var on: TrainingRepository { TrainingRepository(context: context, raisesMaxes: true) }
    private var off: TrainingRepository { TrainingRepository(context: context, raisesMaxes: false) }
    private let now = Date(timeIntervalSince1970: 1_790_000_000)

    @MainActor
    private func prepare() throws {
        let schema = TrainingStore.currentSchema
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        context = ModelContext(container)
        plan = try TrainingPlan(title: "Legs", programme: "PPL", weekday: 0, items: [PlanMovement(name: "Barbell Squat")])
        context.insert(plan)
        context.insert(OneRepMax(exerciseKey: "squat", exerciseName: "Barbell Squat", date: now.addingTimeInterval(-86_400), kilograms: 100))
        try context.save()
    }

    private func set(_ weight: String, _ reps: String = "5", kind: SetKind = .working, mode: ExerciseMetric? = nil) -> LoggedSet {
        LoggedSet(weight: weight, reps: reps, kind: kind, metric: mode)
    }

    /// Ticks one set and gives back the workout.
    private func tick(_ set: LoggedSet, in session: UUID, name: String = "Barbell Squat", with repository: TrainingRepository) throws {
        let movement = WorkoutExercise(name: name, metric: set.metric, sourcePlanID: plan.id)
        try repository.saveSets([(movement, set)], plan: plan, sessionID: session, startedAt: now, now: now)
    }

    private func maxes(_ key: String = "squat") throws -> [Double] {
        try context.fetch(FetchDescriptor<OneRepMax>(sortBy: [SortDescriptor(\OneRepMax.kilograms)]))
            .filter { $0.exerciseKey == key }.map(\.kilograms)
    }

    @MainActor
    func testAHeavierSetBecomesTheNewMaxWhateverTheReps() throws {
        try prepare()
        let session = UUID(), top = set("120", "5")
        try tick(top, in: session, with: on)
        XCTAssertEqual(try maxes(), [100, 120], "The weight lifted, not an estimate, and the old one stays in the history")
        XCTAssertEqual(RaisedMax.sets(among: [top.id, UUID()], in: context), [top.id])
        let saved = try XCTUnwrap(context.fetch(FetchDescriptor<OneRepMax>()).first { $0.kilograms == 120 })
        XCTAssertEqual(saved.date, now)
        XCTAssertEqual(saved.exerciseName, "Barbell Squat")
        try tick(set("120", "3"), in: session, with: on)
        try tick(set("110"), in: session, with: on)
        XCTAssertEqual(try maxes(), [100, 120], "Matching it or lifting less changes nothing")
    }

    @MainActor
    func testNothingChangesWhileTheSettingIsOff() throws {
        try prepare()
        try tick(set("120"), in: UUID(), with: off)
        XCTAssertEqual(try maxes(), [100])
    }

    @MainActor
    func testOnlyRealLiftsOfAnExerciseWithAMaxCount() throws {
        try prepare()
        let session = UUID()
        try tick(set("120", kind: .warmUp), in: session, with: on)
        try tick(set("120", mode: .added), in: session, with: on)
        try tick(set("120", mode: .assisted), in: session, with: on)
        try tick(set("200"), in: session, name: "Garage press", with: on)
        XCTAssertEqual(try maxes(), [100])
        XCTAssertEqual(try maxes("custom:garage press"), [], "The first 1RM is entered by hand")
    }

    @MainActor
    func testAWorkoutHoldsOneMaxAndFallsBackWhenItsSetGoes() throws {
        try prepare()
        let session = UUID(), first = set("110"), second = set("120")
        try tick(first, in: session, with: on)
        try tick(second, in: session, with: on)
        XCTAssertEqual(try maxes(), [100, 120])
        let copy = WorkoutCopy(try XCTUnwrap(SessionEntry.find(session, in: context)))
        try on.deleteSet(second.id, in: session)
        XCTAssertEqual(try maxes(), [100, 110])
        try on.undo(workout: copy, plan: plan, movements: nil)
        XCTAssertEqual(try maxes(), [100, 120])
        try on.deleteWorkout(try XCTUnwrap(SessionEntry.find(session, in: context)))
        XCTAssertEqual(try maxes(), [100])
        XCTAssertEqual(try WorkoutSetIndex.mismatches(in: context), [])
    }

    @MainActor
    func testCorrectingTheSetCorrectsTheMax() throws {
        try prepare()
        let session = UUID()
        var typo = set("1200")
        try tick(typo, in: session, with: on)
        XCTAssertEqual(try maxes(), [100, 1200])
        typo.weight = "120"
        // Also with the setting off since, or a typing mistake would stay.
        try off.correctSet(typo, in: session)
        XCTAssertEqual(try maxes(), [100, 120])
        typo.weight = "90"
        try on.correctSet(typo, in: session)
        XCTAssertEqual(try maxes(), [100])
        typo.weight = "105"
        try on.correctSet(typo, in: session)
        XCTAssertEqual(try maxes(), [100, 105])
    }

    @MainActor
    func testAMaxChangedOrDeletedByHandIsLeftAlone() throws {
        try prepare()
        let session = UUID(), top = set("120")
        try tick(top, in: session, with: on)
        let raised = try XCTUnwrap(context.fetch(FetchDescriptor<OneRepMax>()).first { $0.id == top.id })
        raised.kilograms = 125
        try context.save()
        try on.deleteSet(top.id, in: session)
        XCTAssertEqual(try maxes(), [100, 125])

        let other = UUID(), heavy = set("130")
        try tick(heavy, in: other, with: on)
        context.delete(try XCTUnwrap(context.fetch(FetchDescriptor<OneRepMax>()).first { $0.id == heavy.id }))
        try context.save()
        try tick(set("60"), in: other, with: on)
        XCTAssertEqual(try maxes(), [100, 125], "A deleted 1RM doesn’t come back with the next set")
    }

    @MainActor
    func testALaterRecordDoesNotTakeAwayAnEarlierOne() throws {
        try prepare()
        let first = UUID()
        var early = set("120")
        try tick(early, in: first, with: on)
        let later = OneRepMax(exerciseKey: "squat", exerciseName: "Barbell Squat", date: now.addingTimeInterval(86_400), kilograms: 140)
        context.insert(later)
        try context.save()
        early.weight = "122.5"
        try on.correctSet(early, in: first)
        XCTAssertEqual(try maxes(), [100, 122.5, 140])
    }

    @MainActor
    func testEditingAWorkoutMovesItsMax() throws {
        try prepare()
        let session = UUID(), top = set("120")
        try tick(top, in: session, with: on)
        let workout = try XCTUnwrap(SessionEntry.find(session, in: context))
        var movements = try workout.exercises()
        let start = now.addingTimeInterval(-3_600 * 12 * 3)
        context.insert(OneRepMax(exerciseKey: "deadlift", exerciseName: "Deadlift", date: start.addingTimeInterval(-86_400), kilograms: 115))
        try on.updateWorkout(workout, start: start, end: start.addingTimeInterval(1_800), notes: "", exercises: movements)
        XCTAssertEqual(try context.fetch(FetchDescriptor<OneRepMax>()).first { $0.id == top.id }?.date, start)
        // The same set, moved to another exercise.
        movements[0].name = "Deadlift"
        movements[0].catalogueID = "deadlift"
        try on.updateWorkout(workout, start: start, end: start.addingTimeInterval(1_800), notes: "", exercises: movements)
        XCTAssertEqual(try maxes(), [100])
        XCTAssertEqual(try maxes("deadlift"), [115, 120])
    }

    @MainActor
    func testTheClassicTrackerRaisesTheHeaviestOfTheSetsItSaves() throws {
        try prepare()
        let entry = WorkoutExercise(name: "Barbell Squat", sets: [set("110"), set("120"), set("115")],
                                    sourcePlanID: plan.id, sourceMovementID: UUID())
        try on.saveDay([entry], plan: plan, sessionID: UUID(), startedAt: now, now: now)
        XCTAssertEqual(try maxes(), [100, 120])
    }
}
