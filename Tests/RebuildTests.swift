import XCTest
import SwiftData
@testable import TrainingLog

final class RebuildTests: XCTestCase {
    func testUpNextFollowsTheOrderAfterTheLatestLoggedOrSkippedDay() {
        let a = UUID(), b = UUID(), c = UUID()
        let order = [a, b, c]
        let t = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertNil(UpNext.next([], lastLogged: nil, skipped: nil))
        XCTAssertEqual(UpNext.next(order, lastLogged: nil, skipped: nil), a)
        XCTAssertEqual(UpNext.next(order, lastLogged: .init(planID: a, date: t), skipped: nil), b)
        XCTAssertEqual(UpNext.next(order, lastLogged: .init(planID: c, date: t), skipped: nil), a)
        // Skipping the suggested day moves on from it.
        XCTAssertEqual(UpNext.next(order, lastLogged: .init(planID: a, date: t),
                                   skipped: .init(planID: b, date: t.addingTimeInterval(60))), c)
        // Logging after a skip wins.
        XCTAssertEqual(UpNext.next(order, lastLogged: .init(planID: b, date: t.addingTimeInterval(120)),
                                   skipped: .init(planID: a, date: t)), c)
        // A deleted day falls back to the first day.
        XCTAssertEqual(UpNext.next(order, lastLogged: .init(planID: UUID(), date: t), skipped: nil), a)
        let mark = UpNext.Mark(planID: b, date: t)
        XCTAssertEqual(UpNext.decode(UpNext.encode(mark)), mark)
        XCTAssertNil(UpNext.decode(""))
        XCTAssertNil(UpNext.decode("not a mark"))
    }

    func testKilogramTextDropsTrailingZeros() {
        XCTAssertEqual(80.0.kilogramText, "80")
        XCTAssertEqual(82.5.kilogramText, "82.5")
        XCTAssertEqual(1.25.kilogramText, "1.25")
        XCTAssertEqual(LoggedSet(weight: 82.5.kilogramText).kilograms, 82.5)
    }

    @MainActor
    func testDeletingAWorkoutRemovesItsSetsAndSummariesOnly() throws {
        let schema = TrainingStore.currentSchema
        let store = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        let context = store.mainContext
        let sessions = try SyntheticHistory.sessions(6)
        for session in sessions { context.insert(session) }
        try context.save()
        try WorkoutSetIndex.backfill(store)
        let before = try context.fetchCount(FetchDescriptor<ExerciseSummary>())
        try TrainingRepository(context: context).deleteWorkout(sessions[2])
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<WorkoutSession>()), 5)
        XCTAssertLessThan(try context.fetchCount(FetchDescriptor<ExerciseSummary>()), before)
        XCTAssertEqual(try WorkoutSetIndex.mismatches(in: context), [])
    }
}
