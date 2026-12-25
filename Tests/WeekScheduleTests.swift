import XCTest
@testable import TrainingLog

/// A program day chosen for each weekday, and what Home suggests from it.
final class WeekScheduleTests: XCTestCase {
    private let push = UUID(), pull = UUID(), legs = UUID(), upper = UUID()
    private var plans: Set<UUID> { [push, pull, legs, upper] }

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Australia/Brisbane")!
        calendar.firstWeekday = 2
        return calendar
    }

    /// Monday to Friday: push, pull, legs, upper, then legs again. 1 is Sunday.
    private var week: WeekSchedule { WeekSchedule(on: true, days: [2: push, 3: pull, 4: legs, 5: upper, 6: legs]) }

    /// The evening of a day in December 2026. The 21st is a Monday.
    private func day(_ number: Int, hour: Int = 18) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: number, hour: hour))!
    }

    private func upcoming(_ schedule: WeekSchedule, on number: Int, logged: [UUID: Int] = [:], skipped: Date? = nil) -> [WeekSchedule.Slot] {
        schedule.upcoming(plans, logged: logged.mapValues { day($0) }, skipped: skipped, now: day(number), calendar: calendar)
    }

    private func next(_ schedule: WeekSchedule, on number: Int, logged: [UUID: Int] = [:], skipped: Date? = nil) -> WeekSchedule.Slot? {
        WeekSchedule.next(upcoming(schedule, on: number, logged: logged, skipped: skipped), skipped: skipped)
    }

    private func slot(_ plan: UUID, _ number: Int) -> WeekSchedule.Slot {
        WeekSchedule.Slot(planID: plan, date: calendar.startOfDay(for: day(number)))
    }

    func testTodayIsSuggestedUntilItIsDone() {
        XCTAssertEqual(next(week, on: 21), slot(push, 21))
        XCTAssertEqual(next(week, on: 21, logged: [push: 21]), slot(pull, 22))
        XCTAssertEqual(next(week, on: 23, logged: [push: 21, pull: 22]), slot(legs, 23))
        // Legs is on twice, so doing it on Wednesday still leaves Friday.
        XCTAssertEqual(next(week, on: 25, logged: [legs: 23, upper: 24]), slot(legs, 25))
        // A missed day isn't carried over: the calendar decides.
        XCTAssertEqual(next(week, on: 24, logged: [push: 21]), slot(upper, 24))
    }

    func testARestDaySuggestsTheNextTrainingDay() {
        XCTAssertEqual(next(week, on: 26, logged: [legs: 25]), slot(push, 28))
        // Doing it early, on the rest day, moves on to the day after.
        XCTAssertEqual(next(week, on: 27, logged: [legs: 25, push: 27]), slot(pull, 29))
        XCTAssertEqual(next(week, on: 28, logged: [legs: 25, push: 27]), slot(pull, 29))
    }

    func testCatchingUpLateDoesNotUseUpTheNextOne() {
        let mondays = WeekSchedule(on: true, days: [2: push])
        XCTAssertEqual(next(mondays, on: 23, logged: [push: 23]), slot(push, 28))
        XCTAssertEqual(next(mondays, on: 21, logged: [push: 21]), slot(push, 28))
    }

    func testSkippingMovesAlongTheWeekThenComesBackToToday() throws {
        var skipped: Date?
        var seen: [UUID] = []
        for _ in 0..<5 {
            let slots = upcoming(week, on: 21, skipped: skipped)
            let current = try XCTUnwrap(WeekSchedule.next(slots, skipped: skipped))
            seen.append(current.planID)
            skipped = WeekSchedule.skipping(current, of: slots)
        }
        XCTAssertEqual(seen, [push, pull, legs, upper, legs])
        XCTAssertNil(skipped)
        XCTAssertEqual(next(week, on: 21, skipped: skipped), slot(push, 21))
    }

    func testSkippingTodayLastsUntilTomorrow() {
        let skipped = WeekSchedule.skipping(slot(push, 21), of: upcoming(week, on: 21))
        XCTAssertEqual(next(week, on: 21, skipped: skipped), slot(pull, 22))
        XCTAssertEqual(next(week, on: 22, skipped: skipped), slot(pull, 22))
        XCTAssertEqual(next(week, on: 23, skipped: skipped), slot(legs, 23))
        // Doing tomorrow's instead of today's counts for tomorrow.
        XCTAssertEqual(next(week, on: 22, logged: [pull: 21], skipped: skipped), slot(legs, 23))
    }

    func testDaysThatAreOffOrDeletedAreLeftOut() {
        XCTAssertEqual(week.weekdays(plans, calendar: calendar), [2, 3, 4, 5, 6])
        var sunday = calendar
        sunday.firstWeekday = 1
        XCTAssertEqual(WeekSchedule(on: true, days: [1: push, 7: pull]).weekdays(plans, calendar: sunday), [1, 7])
        XCTAssertEqual(WeekSchedule(on: true, days: [1: push, 7: pull]).weekdays(plans, calendar: calendar), [7, 1])
        XCTAssertEqual(week.weekdays([push], calendar: calendar), [2])
        XCTAssertTrue(upcoming(WeekSchedule(on: false, days: week.days), on: 21).isEmpty)
        XCTAssertTrue(upcoming(WeekSchedule(on: true), on: 21).isEmpty)
        var changed = week
        changed.remove(legs)
        XCTAssertEqual(changed.days, [2: push, 3: pull, 5: upper])
    }

    func testTheScheduleIsKeptWithTheOtherSettings() throws {
        var settings = CustomSettings()
        XCTAssertFalse(settings.week.on)
        settings.week = week
        let data = try JSONEncoder().encode(settings)
        XCTAssertEqual(try JSONDecoder().decode(CustomSettings.self, from: data), settings)
        // Settings saved before 4.2 have no schedule, and a damaged one doesn't take the rest with it.
        var stored = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        stored["week"] = nil
        stored["weeklyGoal"] = 5
        var older = try JSONDecoder().decode(CustomSettings.self, from: JSONSerialization.data(withJSONObject: stored))
        XCTAssertEqual(older.week, WeekSchedule())
        stored["week"] = ["on": "maybe"]
        older = try JSONDecoder().decode(CustomSettings.self, from: JSONSerialization.data(withJSONObject: stored))
        XCTAssertEqual(older.week, WeekSchedule())
        XCTAssertEqual(older.weeklyGoal, 5)
    }
}
