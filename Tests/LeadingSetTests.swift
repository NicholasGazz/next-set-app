import XCTest
@testable import TrainingLog

/// The set Stats names under its number has to be the one the number came from.
final class LeadingSetTests: XCTestCase {
    private func set(_ kg: String, _ reps: String, _ mode: ExerciseMetric = .load) -> LoggedSet {
        LoggedSet(weight: kg, reps: reps, metric: mode)
    }

    private func name(_ sets: [LoggedSet], _ metric: String, _ formula: OneRMFormula = .epley) -> String? {
        LeadingSet.of(sets, metric: metric, formula: formula)?.detail
    }

    func testTheNamedSetMatchesTheMetric() {
        // 90 × 8 is worth 114 kg by Epley, more than 95 × 5 at 110.8 kg.
        let sets = [set("95", "5"), set("90", "8"), set("60", "15")]
        XCTAssertEqual(name(sets, "Estimated 1RM"), "90 kg × 8")
        XCTAssertEqual(name(sets, "Weight"), "95 kg × 5")
        XCTAssertEqual(name(sets, "Reps"), "60 kg × 15")
        XCTAssertNil(name(sets, "Heaviest single"))
        XCTAssertNil(name(sets, "Volume"))
        XCTAssertNil(name([], "Estimated 1RM"))
    }

    func testMoreRepsSettlesATieAndLessHelpIsBetter() {
        XCTAssertEqual(name([set("90", "6"), set("90", "8")], "Weight"), "90 kg × 8")
        let assisted = [set("22.5", "8", .assisted), set("20", "6", .assisted), set("20", "7", .assisted)]
        XCTAssertEqual(name(assisted, "Least assistance"), "20 kg assistance × 7")
    }

    /// Sets of more than ten reps give no estimate, so none is named.
    func testNoSetIsNamedWithoutAnEstimate() {
        XCTAssertNil(name([set("60", "15")], "Estimated 1RM"))
    }
}
