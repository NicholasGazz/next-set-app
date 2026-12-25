import Foundation
import SwiftData
import XCTest
@testable import TrainingLog

final class SessionAndChartTests: XCTestCase {
    @MainActor func testPartialSaveRetryAndSeparateWorkout() throws {
        let schema = Schema(versionedSchema: TrainingSchemaV7.self)
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        let context = container.mainContext
        let plan = try TrainingPlan(title: "Push", programme: "Split", weekday: 0,
                                    items: [PlanMovement(name: "Bench", sets: 2, weight: "80")])
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        var first = try plan.session().exercises()
        var second = try plan.session().exercises()
        first[0].sets[0].reps = "8"
        second[0].sets[1].reps = "7"
        let id = UUID()
        for entries in [first, second, second] {
            _ = try SessionEntry.append(entries, plan: plan, sessionID: id, startedAt: start,
                                        now: start.addingTimeInterval(60), in: context)
            try context.save()
        }
        let row = try XCTUnwrap(SessionEntry.latest(for: plan.id, on: start, in: context))
        XCTAssertEqual(row.id, id)
        XCTAssertEqual(row.startedAt, start)
        XCTAssertEqual(row.finishedAt, start.addingTimeInterval(60))
        XCTAssertEqual(try row.exercises().flatMap { $0.sets.compactMap(\.programmeSetIndex) }, [0, 1])
        _ = try SessionEntry.append(first, plan: plan, sessionID: UUID(), startedAt: start.addingTimeInterval(100),
                                    now: start.addingTimeInterval(120), in: context)
        try context.save()
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<WorkoutSession>()), 2)
    }

    func testChartLookupCostAndPeakRetention() {
        for count in [100, 1_000, 5_000] {
            var comparisons = 0
            let index = ChartLookup.lowerBound(count: count) { i in
                comparisons += 1
                return i >= count - 2
            }
            XCTAssertEqual(index, count - 2)
            XCTAssertLessThanOrEqual(comparisons, Int(ceil(log2(Double(count + 1)))))
            let samples = Array(0..<count)
            let peak = count / 3
            let chart = ChartLookup.envelope(samples) { $0 == peak ? 100 : 0 }
            XCTAssertEqual(chart.first, samples.first)
            XCTAssertEqual(chart.last, samples.last)
            XCTAssertTrue(chart.contains(peak))
            XCTAssertLessThanOrEqual(chart.count, 360)
        }
    }

    func testDeloadRoundsToConfiguredIncrement() throws {
        let movement = PlanMovement(name: "Bench", weight: "83", rule: ProgressionRule(method: .double, increment: 2.5))
        let copy = try XCTUnwrap(ProgrammeEntry.deloadItems([movement], percent: 80).first)
        XCTAssertEqual(Double(copy.weight), 67.5)
        XCTAssertEqual(copy.rule?.increment, 2.5)
    }
}
