import XCTest
import SwiftData
@testable import TrainingLog

/// The weekly and monthly review. "Now" is Tuesday 22 December 2026, so the last full week is 14–20 December.
final class ProgressReviewTests: XCTestCase {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = 2
        return calendar
    }()

    private var now: Date { day(12, 22, hour: 10) }

    private func day(_ month: Int, _ day: Int, hour: Int = 18) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour)) ?? .distantPast
    }

    @MainActor private func makeStore() throws -> ModelContainer {
        let schema = TrainingStore.currentSchema
        return try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
    }

    private func lift(_ name: String, _ id: String, _ weight: String, _ reps: String, sets: Int = 3, at date: Date,
                      deload: Bool = false) -> WorkoutExercise {
        let rows = (0..<sets).map { _ in LoggedSet(weight: weight, reps: reps, completedAt: date) }
        var movement = WorkoutExercise(name: name, sets: rows, catalogueID: id)
        if deload { movement.isDeload = true }
        return movement
    }

    private func bench(_ weight: String, _ reps: String = "5", at date: Date, deload: Bool = false) -> WorkoutExercise {
        lift("Barbell Bench Press", "bench-press", weight, reps, at: date, deload: deload)
    }

    private func squat(_ weight: String, at date: Date) -> WorkoutExercise {
        lift("Barbell Back Squat", "squat", weight, "5", at: date)
    }

    @MainActor private func add(_ date: Date, _ movements: [WorkoutExercise], to context: ModelContext) throws {
        let session = WorkoutSession()
        session.startedAt = date
        session.finishedAt = date.addingTimeInterval(3600)
        try session.replaceExercises(movements)
        context.insert(session)
        try WorkoutSetIndex.update(session, in: context)
        try context.save()
    }

    @MainActor private func load(_ span: ReviewSpan, _ date: Date, _ context: ModelContext,
                                   targets: [String: Int] = [:]) throws -> ProgressReview {
        try XCTUnwrap(ProgressReview.load(span, containing: date, in: context, now: now, calendar: calendar,
                                          settings: CustomSettings(), targets: targets))
    }

    @MainActor func testWeekIsComparedWithTheWeekBefore() throws {
        let store = try makeStore()
        let context = store.mainContext
        for date in [day(11, 24), day(12, 1)] { try add(date, [bench("100", at: date)], to: context) }
        try add(day(12, 8), [bench("100", at: day(12, 8)), squat("140", at: day(12, 8))], to: context)
        try add(day(12, 15), [bench("100", at: day(12, 15))], to: context)
        try add(day(12, 17), [squat("142.5", at: day(12, 17))], to: context)
        // Late on Sunday belongs to that week, and midnight on Monday to the next.
        try add(day(12, 20, hour: 23), [lift("Plank", "plank-test", "", "30", sets: 0, at: day(12, 20))], to: context)
        try add(day(12, 21, hour: 0), [bench("100", at: day(12, 21, hour: 0))], to: context)
        context.insert(WeighIn(kilograms: 104, recordedAt: day(12, 14)))
        context.insert(WeighIn(kilograms: 105, recordedAt: day(12, 16)))
        context.insert(WeighIn(kilograms: 106, recordedAt: day(12, 9)))
        try context.save()

        let date = try ProgressReview.latest(.week, in: context, now: now, calendar: calendar)
        XCTAssertEqual(calendar.component(.day, from: date), 14)
        let quads = try XCTUnwrap(ExerciseCatalogue.byID["squat"]?.primary.first)
        let review = try load(.week, date, context, targets: [quads: 10])
        XCTAssertEqual(ProgressReview.title(.week, review.interval, now: now, calendar: calendar), "14–20 December")
        XCTAssertFalse(review.inProgress)
        XCTAssertTrue(review.hasEarlier)
        XCTAssertEqual(review.totals.sessions, 3)
        XCTAssertEqual(review.totals.sets, 6)
        XCTAssertEqual(review.totals.volume, 3 * 5 * (100 + 142.5), accuracy: 0.001)
        XCTAssertEqual(review.previous, ProgressReview.Totals(sessions: 1, sets: 6, volume: 3600))
        XCTAssertEqual(ProgressReview.percent(review.totals.volume, from: review.previous.volume), 1)
        XCTAssertEqual(review.bars.map(\.volume), [0, 1500, 0, 2137.5, 0, 0, 0])
        XCTAssertEqual(review.bars.map(\.id), Array(0...6), "A weekday keeps its bar from week to week")
        XCTAssertEqual(review.averageWeight, 104.5)
        XCTAssertEqual(review.previousWeight, 106)

        XCTAssertEqual(review.lifts.map(\.name), ["Squat", "Bench"])
        XCTAssertEqual(review.lifts.first?.bestSet, "142.5 kg × 5")
        XCTAssertEqual(try XCTUnwrap(review.lifts.first?.change), 2.5 * (1 + 5.0 / 30), accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(review.lifts.last?.change), 0, accuracy: 0.001)
        XCTAssertEqual(review.stalls.map(\.key), ["bench-press"])
        XCTAssertEqual(review.stalls.first?.weeks, 3)
        XCTAssertEqual(review.stalls.first?.sessions, 3)
        XCTAssertEqual(review.stalls.first?.matched, true)
        XCTAssertEqual(review.finding, "Squat went up. Bench hasn’t gone up for 3 weeks.")
        XCTAssertEqual(review.muscles.first?.done, 3)
        XCTAssertEqual(review.muscles.first?.short, 7)
    }

    @MainActor func testThisWeekIsComparedWithTheSameDays() throws {
        let store = try makeStore()
        let context = store.mainContext
        for date in [day(12, 14), day(12, 15), day(12, 18), day(12, 21)] {
            try add(date, [bench("100", at: date)], to: context)
        }
        let review = try load(.week, now, context)
        XCTAssertTrue(review.inProgress)
        XCTAssertEqual(review.totals.sessions, 1)
        // Monday and Tuesday of last week, but not Friday.
        XCTAssertEqual(review.previous.sessions, 2)
        XCTAssertTrue(review.stalls.isEmpty)
    }

    @MainActor func testStallRule() throws {
        func stalls(_ entries: [(Date, String, Bool)]) throws -> [ProgressReview.Stall] {
            let store = try makeStore()
            for (date, weight, deload) in entries {
                try add(date, [bench(weight, at: date, deload: deload)], to: store.mainContext)
            }
            return try load(.week, day(12, 15), store.mainContext).stalls
        }
        let steady: [(Date, String, Bool)] = [(day(11, 24), "100", false), (day(12, 1), "100", false),
                                              (day(12, 8), "95", false), (day(12, 15), "95", false)]
        let found = try stalls(steady)
        XCTAssertEqual(found.first?.bestSet, "100 kg × 5")
        XCTAssertEqual(found.first?.matched, false)
        // Two sessions, or less than three weeks, isn't enough.
        XCTAssertTrue(try stalls(Array(steady.dropLast(2)) + [(day(12, 15), "100", false)]).isEmpty)
        XCTAssertTrue(try stalls([(day(12, 1), "100", false), (day(12, 5), "100", false), (day(12, 10), "100", false),
                                  (day(12, 15), "100", false)]).isEmpty)
        // An increase clears it, and a planned deload doesn't count as a session.
        XCTAssertTrue(try stalls(Array(steady.dropLast()) + [(day(12, 15), "102.5", false)]).isEmpty)
        XCTAssertTrue(try stalls([(day(11, 24), "100", false), (day(12, 1), "100", false), (day(12, 8), "60", true),
                                  (day(12, 15), "100", false)]).isEmpty)
        // A best from before a long break is left out.
        XCTAssertTrue(try stalls([(day(6, 1), "140", false), (day(12, 1), "90", false), (day(12, 8), "95", false),
                                  (day(12, 15), "100", false)]).isEmpty)
        // A lift that wasn't trained that week isn't mentioned.
        XCTAssertTrue(try stalls([(day(11, 10), "100", false), (day(11, 17), "100", false), (day(11, 24), "100", false),
                                  (day(12, 8), "100", false)]).isEmpty)
    }

    @MainActor func testMonthShowsSixMonthsAndBodyChanges() throws {
        let store = try makeStore()
        let context = store.mainContext
        for date in [day(7, 6), day(10, 5), day(10, 7), day(11, 1), day(11, 1, hour: 20), day(11, 30, hour: 23), day(12, 1, hour: 0)] {
            try add(date, [bench("100", at: date)], to: context)
        }
        func measure(_ site: String, _ value: Double, _ date: Date) {
            let row = BodyMeasurement(site: site, value: value)
            row.date = date
            context.insert(row)
        }
        measure("Waist", 98, day(9, 1))
        measure("Waist", 96, day(10, 28))
        measure("Waist", 95, day(11, 10))
        measure("Waist", 94.5, day(11, 28))
        measure("Waist", 90, day(12, 5))
        measure("Hips", 100, day(11, 3))
        try context.save()

        let date = try ProgressReview.latest(.month, in: context, now: now, calendar: calendar)
        let review = try load(.month, date, context)
        XCTAssertEqual(calendar.component(.month, from: review.interval.start), 11)
        XCTAssertEqual(review.totals.sessions, 3)
        XCTAssertEqual(review.previous.sessions, 2)
        XCTAssertEqual(review.bars.map { calendar.component(.month, from: $0.start) }, [6, 7, 8, 9, 10, 11])
        XCTAssertEqual(review.bars.map(\.id), (6...11).map { 2026 * 12 + $0 }, "A month is the same bar wherever it is shown")
        XCTAssertEqual(review.bars.map(\.volume), [0, 1500, 0, 0, 3000, 4500])
        XCTAssertEqual(Set(review.trainedDays.map { calendar.component(.day, from: $0) }), [1, 30])
        XCTAssertEqual(review.body.map(\.site), ["Waist"])
        XCTAssertEqual(review.body.first?.from, 96)
        XCTAssertEqual(review.body.first?.to, 94.5)
        XCTAssertTrue(review.muscles.isEmpty)
    }

    @MainActor func testFirstWeekOpensOnTheWeekInProgress() throws {
        let store = try makeStore()
        let context = store.mainContext
        XCTAssertEqual(try load(.week, day(12, 15), context).finding, "No workouts that week.")
        try add(day(12, 21), [bench("100", at: day(12, 21))], to: context)
        let date = try ProgressReview.latest(.week, in: context, now: now, calendar: calendar)
        let review = try load(.week, date, context)
        XCTAssertTrue(review.inProgress)
        XCTAssertFalse(review.hasEarlier)
        XCTAssertNil(review.lifts.first?.change)
        XCTAssertEqual(review.finding, "No lifts to compare with the week before.")
    }

    func testWording() {
        XCTAssertEqual(ProgressReview.list(["Squat"]), "Squat")
        XCTAssertEqual(ProgressReview.list(["Squat", "Bench"]), "Squat and Bench")
        XCTAssertEqual(ProgressReview.list(["Squat", "Bench", "Row"]), "Squat, Bench and Row")
        XCTAssertEqual(ProgressReview.list(["Squat", "Bench", "Row", "Curl"]), "Squat, Bench and 2 other lifts")
        XCTAssertEqual(ProgressReview.mass(640), "640 kg")
        XCTAssertEqual(ProgressReview.mass(14_800), "14.8 t")
        XCTAssertNil(ProgressReview.percent(100, from: 0))
    }

    @MainActor func testReviewStaysQuickWithALongHistory() throws {
        let store = try makeStore()
        let context = store.mainContext
        let sessions = try SyntheticHistory.sessions(1_000)
        for session in sessions { context.insert(session) }
        try context.save()
        try WorkoutSetIndex.backfill(store)
        let last = try XCTUnwrap(sessions.last?.startedAt)
        for span in ReviewSpan.allCases {
            let start = CFAbsoluteTimeGetCurrent()
            let review = try XCTUnwrap(ProgressReview.load(span, containing: last, in: context, now: last.addingTimeInterval(7200),
                                                           calendar: calendar, settings: CustomSettings()))
            let time = CFAbsoluteTimeGetCurrent() - start
            print("SPEED Progress \(span.rawValue) with 1000 workouts: \(String(format: "%.4f", time)) s")
            XCTAssertGreaterThan(review.totals.sessions, 0)
            XCTAssertLessThan(time, 1)
        }
    }
}
