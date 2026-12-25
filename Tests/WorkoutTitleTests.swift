import XCTest
@testable import TrainingLog

final class WorkoutTitleTests: XCTestCase {
    private func exercise(_ name: String, day: UUID? = nil) -> WorkoutExercise {
        var exercise = WorkoutExercise(name: name)
        exercise.sourcePlanID = day
        return exercise
    }

    func testTitleComesFromTheProgramDay() {
        let legs = UUID(), push = UUID()
        let days = [legs: "Legs", push: "Push"]
        XCTAssertEqual(WorkoutTitle.text(notes: "Felt good", exercises: [exercise("Squat", day: legs), exercise("Curl", day: legs)], days: days), "Legs")
        XCTAssertEqual(WorkoutTitle.text(notes: "", exercises: [exercise("Bench", day: push), exercise("Squat", day: legs)], days: days), "Push and Legs")
    }

    func testTitleWithoutAProgramDay() {
        // The day was deleted, or the workout never had one.
        let gone = exercise("Squat", day: UUID())
        XCTAssertEqual(WorkoutTitle.text(notes: "Hotel gym", exercises: [gone], days: [:]), "Hotel gym")
        XCTAssertEqual(WorkoutTitle.text(notes: "", exercises: [gone, exercise("Row")], days: [:]), "Squat, Row")
        XCTAssertEqual(WorkoutTitle.text(notes: "", exercises: [], days: [:]), "Workout")
    }

    func testTimesSayAmOrPmOnce() {
        XCTAssertEqual(WorkoutTitle.span("9:12 am", "10:21 am"), "9:12 to 10:21 am")
        XCTAssertEqual(WorkoutTitle.span("9:12\u{202F}am", "10:21\u{202F}am"), "9:12 to 10:21\u{202F}am")
        XCTAssertEqual(WorkoutTitle.span("11:50 am", "1:05 pm"), "11:50 am to 1:05 pm")
        XCTAssertEqual(WorkoutTitle.span("09:12", "10:21"), "09:12 to 10:21")
        XCTAssertEqual(WorkoutTitle.span("9:12 am", nil), "9:12 am")
        XCTAssertEqual(WorkoutTitle.span("9:12 am", "9:12 am"), "9:12 am")
    }
}
