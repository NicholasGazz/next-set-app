import XCTest
@testable import TrainingLog

/// The sums and decisions behind the animations. How they look and feel needs an iPhone.
final class MotionTests: XCTestCase {
    private func card(_ saved: [Bool], ended: Bool = false) -> DayCard {
        DayCard(movement: WorkoutExercise(name: "Bench", sets: []),
                rows: saved.enumerated().map { DayRow(set: LoggedSet(weight: "100", reps: "5"), slot: $0.offset, saved: $0.element) },
                ended: ended, id: UUID())
    }

    @MainActor func testAnExerciseIsFinishedWhenEverySetIsSaved() {
        XCTAssertTrue(card([true, true, true]).isFinished)
        XCTAssertFalse(card([true, false, true]).isFinished)
        XCTAssertFalse(card([]).isFinished, "Nothing to do isn't the same as done")
        XCTAssertFalse(card([true], ended: true).isFinished, "It was swapped for another exercise")
        XCTAssertEqual(AllSaved.text(1), "Set saved")
        XCTAssertEqual(AllSaved.text(3), "All 3 sets saved")
    }

    func testTheWeeklyGoalIsMetOnce() {
        let two = TrainedWeek(sessions: 2, goal: 3), three = TrainedWeek(sessions: 3, goal: 3), four = TrainedWeek(sessions: 4, goal: 3)
        XCTAssertTrue(three.meetsGoal(after: two))
        XCTAssertFalse(four.meetsGoal(after: three))
        XCTAssertFalse(two.meetsGoal(after: three))
        XCTAssertFalse(TrainedWeek(sessions: 2, goal: 2).meetsGoal(after: two), "Only the goal changed")
        XCTAssertEqual(two.share, 2.0 / 3, accuracy: 0.0001)
        XCTAssertEqual(four.share, 1)
        XCTAssertEqual(TrainedWeek(sessions: 0, goal: 0).share, 0)
    }

    @MainActor func testOnlyABeatenMaxIsANewBest() {
        XCTAssertEqual(OneRepMaxEditor.gain(142.5, over: 140), 2.5)
        XCTAssertNil(OneRepMaxEditor.gain(140, over: 140))
        XCTAssertNil(OneRepMaxEditor.gain(130, over: 140))
        XCTAssertNil(OneRepMaxEditor.gain(140, over: nil), "The first one has nothing to beat")
    }

    @MainActor func testAShakeStartsAndEndsInPlace() {
        for count in [0.0, 1, 2, 7] { XCTAssertEqual(Nudge.offset(at: count), 0, accuracy: 0.0001) }
        let shake = stride(from: 0.0, through: 1, by: 0.01).map { Nudge.offset(at: $0) }
        XCTAssertLessThanOrEqual(shake.map(abs).max() ?? 0, 6)
        XCTAssertGreaterThan(shake.max() ?? 0, 3)
        XCTAssertLessThan(shake.min() ?? 0, -3)
    }

    /// The hole has to start as the ring's own middle, only ever widen, and end past the corners of every iPhone.
    func testTheOpeningClearsTheWholeScreen() {
        for (width, height) in [(320.0, 568.0), (393, 852), (440, 956)] {
            let sizes = stride(from: 0.0, through: 1, by: 0.02).map { OpeningMotion.radius($0, width: width, height: height) }
            XCTAssertEqual(sizes[0], 33, accuracy: 0.0001)
            XCTAssertEqual(sizes, sizes.sorted())
            XCTAssertGreaterThan(OpeningMotion.radius(1, width: width, height: height), (width * width + height * height).squareRoot() / 2)
        }
        XCTAssertEqual(OpeningMotion.veil(0), 1)
        XCTAssertEqual(OpeningMotion.veil(1), 0)
        XCTAssertEqual(OpeningMotion.arrow(0), 1)
        XCTAssertEqual(OpeningMotion.arrow(1), 0)
        XCTAssertLessThanOrEqual(OpeningMotion.drawing + OpeningMotion.opening, 0.8)
    }
}
