import XCTest
@testable import TrainingLog

/// What the logging screen says about a set.
final class SetWordingTests: XCTestCase {
    private func set(_ mode: ExerciseMetric, _ weight: String, _ reps: String) -> LoggedSet {
        LoggedSet(weight: weight, reps: reps, metric: mode)
    }

    func testAssistedWeightsAreNamedInTheHeadingAndNotInTheRow() {
        var pullUp = WorkoutExercise(name: "Assisted pull-up", metric: .assisted)
        pullUp.lowerReps = 6
        pullUp.upperReps = 10
        XCTAssertEqual(pullUp.prescription(sets: 3), "3 sets, 6–10 reps, assistance in kg")
        let done = set(.assisted, "102.5", "8")
        XCTAssertEqual(done.line, "102.5 kg × 8")
        XCTAssertEqual(done.shortSummary, "102.5 × 8")
        XCTAssertEqual(done.detail, "102.5 kg assistance × 8")
        XCTAssertEqual(set(.added, "10", "5").detail, "10 kg added × 5")
        XCTAssertEqual(set(.timed, "", "45").line, "45 s")
        XCTAssertEqual(set(.bodyweight, "", "12").detail, "12 reps")
    }

    func testFinishedSetsShareOneLineAtTheLargestSizes() {
        XCTAssertEqual(DayLogView.savedText([0]), "Set 1 saved")
        XCTAssertEqual(DayLogView.savedText([0, 1]), "1 and 2 saved")
        XCTAssertEqual(DayLogView.savedText([1, 2, 3]), "2 to 4 saved")
    }
}
