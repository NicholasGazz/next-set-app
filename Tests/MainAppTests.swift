import XCTest
import UIKit
import SwiftData
@testable import TrainingLog

final class MainAppTests: XCTestCase {
    func testChartSnapsToActualWeighIns() {
        let start = Date(timeIntervalSince1970: 1000)
        let a = WeighIn(kilograms: 80, recordedAt: start)
        let b = WeighIn(kilograms: 82, recordedAt: start)
        let c = WeighIn(kilograms: 79, recordedAt: start.addingTimeInterval(100))
        let rows = [a, b, c]
        XCTAssertNil(WeightChartSelection.nearest([], date: start, kg: nil))
        XCTAssertEqual(WeightChartSelection.nearest(rows, date: start, kg: 81.9)?.id, b.id)
        XCTAssertEqual(WeightChartSelection.nearest(rows, date: .distantPast, kg: nil)?.id, a.id)
        XCTAssertEqual(WeightChartSelection.nearest(rows, date: start.addingTimeInterval(51), kg: 82)?.id, c.id)
        XCTAssertEqual(WeightChartSelection.nearest(rows, date: .distantFuture, kg: nil)?.id, c.id)
    }

    func testRollingWeightSeriesMatchesInclusiveCalendarWindows() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Australia/Sydney")!
        let start = calendar.date(from: DateComponents(year: 2026, month: 10, day: 2))!
        let readings = [0, 0, 1, 5, 6, 7, 15, 29, 30, 48].enumerated().map { index, offset in
            WeighIn(kilograms: Double(70 + index), recordedAt: calendar.date(byAdding: .day, value: offset, to: start)!)
        }
        for days in [7, 30] {
            let actual = RollingWeightAverage.series(readings, days: days, calendar: calendar)
            for (index, row) in readings.enumerated() {
                let cutoff = calendar.date(byAdding: .day, value: 1 - days, to: row.recordedAt)!
                let window = readings.filter { $0.recordedAt >= cutoff && $0.recordedAt <= row.recordedAt }
                XCTAssertEqual(actual[index], window.reduce(0) { $0 + $1.kilograms } / Double(window.count), accuracy: 0.000001)
            }
        }
    }

    @MainActor
    func testTemplateIsolationAndWorkingSetMetrics() throws {
        let plan = try TrainingPlan(title: "Push", programme: "Split", weekday: 2, items: [PlanMovement(name: "Bench", sets: 2, weight: "60")])
        let workout = try plan.session()
        var rows = try workout.exercises()
        rows[0].sets[0].kind = .warmUp
        for i in rows[0].sets.indices { rows[0].sets[i].completedAt = .now; rows[0].sets[i].reps = "5" }
        rows[0].sets[1].weight = "80"
        try workout.replaceExercises(rows)
        workout.finishedAt = .now
        XCTAssertEqual(try plan.items().first?.weight, "60")
        let point = try XCTUnwrap(StrengthPoint.history([workout], exercise: "Bench").first)
        XCTAssertEqual(point.volume, 400)
        XCTAssertEqual(point.weight, 80)
        XCTAssertEqual(try XCTUnwrap(point.estimatedMax), 93.333, accuracy: 0.01)
    }

    func testDeloadCopiesDoNotReplaceUsualProgressionHistory() throws {
        let item = PlanMovement(name: "Bench", weight: "80")
        let deload = try XCTUnwrap(ProgrammeEntry.deloadItems([item], percent: 80).first)
        XCTAssertNotEqual(deload.id, item.id)
        XCTAssertEqual(deload.sets, 2)
        XCTAssertEqual(deload.weight, "64")

        let regularPlan = try TrainingPlan(title: "Push", programme: "Split", weekday: 0, items: [item])
        let deloadPlan = try TrainingPlan(title: "Push deload", programme: "Split", weekday: 0, items: [deload])
        func log(_ plan: TrainingPlan, daysAgo: Int, reps: String) throws -> WorkoutSession {
            let session = try plan.session()
            let date = Date.now.addingTimeInterval(-Double(daysAgo) * 86_400)
            var exercise = try XCTUnwrap(session.exercises().first)
            exercise.sets[0].reps = reps
            session.startedAt = date
            session.finishedAt = date
            try session.replaceExercises(ProgrammeEntry.completed([exercise], at: date))
            return session
        }

        let regular = try log(regularPlan, daysAgo: 2, reps: "8")
        let easier = try log(deloadPlan, daysAgo: 1, reps: "12")
        let next = try XCTUnwrap(regularPlan.session().exercises().first)
        let comparisons = ProgrammeEntry.comparisons(next, history: [easier, regular])
        XCTAssertEqual(comparisons.last[0]?.kilograms, 80)
        XCTAssertEqual(comparisons.last[0]?.reps, "8")
        XCTAssertEqual(Progression.previous(next, in: [easier, regular], before: .now).first?.kilograms, 80)
    }

    func testEncryptedBackupAuthenticatesPassphraseAndContents() throws {
        let source = Data("private records".utf8)
        let passphrase = "mountain river oak sunset"
        let data = try ProtectedBackup.encrypt(source, passphrase: passphrase)
        let backup = try JSONDecoder().decode(ProtectedBackup.self, from: data)
        XCTAssertEqual(try backup.decrypt(passphrase: passphrase), source)
        XCTAssertThrowsError(try backup.decrypt(passphrase: "another passphrase"))

        var tampered = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: String])
        var bytes = try XCTUnwrap(Data(base64Encoded: try XCTUnwrap(tampered["sealed"])))
        bytes[4] ^= 0x01
        tampered["sealed"] = bytes.base64EncodedString()
        let corrupt = try JSONDecoder().decode(ProtectedBackup.self, from: JSONSerialization.data(withJSONObject: tampered))
        XCTAssertThrowsError(try corrupt.decrypt(passphrase: passphrase))
    }

    func testWeeklyExerciseFrequencyCountsSessionsAndRestWeeks() throws {
        var calendar = TrainingWeek.calendar
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let monday = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 23)))
        let saturday = try XCTUnwrap(calendar.date(byAdding: .day, value: 5, to: monday))
        let twoWeeksLater = try XCTUnwrap(calendar.date(byAdding: .day, value: 14, to: monday))
        let sessions = [monday, saturday, twoWeeksLater].map { date in
            StrengthPoint(id: UUID(), date: date, sets: [])
        }

        let points = TrainingWeek.frequency(sessions, calendar: calendar)
        XCTAssertEqual(points.first?.date, monday)
        XCTAssertEqual(points.map(\.value), [2, 0, 1])
    }

    func testAdultBMIUsesMetricHeightAndClassificationBoundaries() {
        XCTAssertEqual(BodyMassIndex(kilograms: 72, centimetres: 200)?.category, .underweight)
        XCTAssertEqual(BodyMassIndex(kilograms: 74, centimetres: 200)?.category, .healthy)
        XCTAssertEqual(BodyMassIndex(kilograms: 100, centimetres: 200)?.category, .overweight)
        XCTAssertEqual(BodyMassIndex(kilograms: 120, centimetres: 200)?.category, .obesity)
        XCTAssertEqual(BodyMassIndex(kilograms: 96, centimetres: 200)?.value, 24)
        XCTAssertNil(BodyMassIndex(kilograms: 96, centimetres: 0))
    }

    /// 24.95 is still in the healthy range, so it can't read as 25.
    func testBodyMassIndexNeverReadsAsTheNextZone() {
        XCTAssertEqual(BodyMassIndex(kilograms: 99.8, centimetres: 200)?.text, "24.9")
        XCTAssertEqual(BodyMassIndex(kilograms: 100, centimetres: 200)?.text, "25.0")
        XCTAssertEqual(BodyMassIndex(kilograms: 73.96, centimetres: 200)?.text, "18.4")
    }

    func testBodyMassIndexSaysHowFarTheZonesOnEitherSideAre() throws {
        // At 200 cm, one BMI point is 4 kg.
        let healthy = try XCTUnwrap(BodyMassIndex(kilograms: 96, centimetres: 200)).neighbours(centimetres: 200)
        XCTAssertEqual(healthy.lighter?.category, .underweight)
        XCTAssertEqual(try XCTUnwrap(healthy.lighter).kilograms, 22, accuracy: 0.0001)
        XCTAssertEqual(healthy.heavier?.category, .overweight)
        XCTAssertEqual(try XCTUnwrap(healthy.heavier).kilograms, 4, accuracy: 0.0001)
        let light = try XCTUnwrap(BodyMassIndex(kilograms: 70, centimetres: 200)).neighbours(centimetres: 200)
        XCTAssertNil(light.lighter)
        XCTAssertEqual(light.heavier?.category, .healthy)
        XCTAssertEqual(try XCTUnwrap(light.heavier).kilograms, 4, accuracy: 0.0001)
        let heavy = try XCTUnwrap(BodyMassIndex(kilograms: 128, centimetres: 200)).neighbours(centimetres: 200)
        XCTAssertEqual(heavy.lighter?.category, .overweight)
        XCTAssertEqual(try XCTUnwrap(heavy.lighter).kilograms, 8, accuracy: 0.0001)
        XCTAssertNil(heavy.heavier)
    }

    func testWeightTrendUsesDistinctDaysAndIgnoresOlderAndFutureReadings() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        func reading(_ offset: Int, _ kg: Double) throws -> (date: Date, kg: Double) {
            (try XCTUnwrap(calendar.date(byAdding: .day, value: offset, to: now)), kg)
        }

        let readings = try [reading(-7, 200), reading(-6, 79), reading(-6, 81),
                            reading(-3, 83), reading(0, 86), reading(1, 10)]
        let up = try XCTUnwrap(WeightTrend(samples: readings, days: 7, now: now, calendar: calendar))
        XCTAssertEqual(up.direction, .up)
        XCTAssertEqual(up.kilogramsPerWeek, 7, accuracy: 0.001)
        let down = try [reading(-6, 86), reading(0, 80)]
        XCTAssertEqual(WeightTrend(samples: down, days: 7, now: now, calendar: calendar)?.direction, .down)
        let steady = try [reading(-6, 80), reading(0, 80)]
        XCTAssertEqual(WeightTrend(samples: steady, days: 7, now: now, calendar: calendar)?.direction, .steady)
        XCTAssertNil(WeightTrend(samples: Array(readings[1...2]), days: 7, now: now, calendar: calendar))
    }

    func testPhotoCaptureDateUsesEmbeddedTimeZone() throws {
        let date = try XCTUnwrap(ProgressPhotoImage.captureDate(timestamp: "2024:02:29 08:30:00", offset: "+11:00"))
        XCTAssertEqual(ISO8601DateFormatter().string(from: date), "2024-02-28T21:30:00Z")
        XCTAssertNil(ProgressPhotoImage.captureDate(timestamp: "invalid", offset: nil))
    }

    @MainActor
    func testRetrospectiveProgressPhotoKeepsCaptureDateInBackup() throws {
        let schema = TrainingStore.currentSchema
        let source = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        let image = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).image { context in
            UIColor.blue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        }
        let data = try XCTUnwrap(image.jpegData(compressionQuality: 1))
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let photo = ProgressPhoto(pose: "Front", data: data, kilograms: nil)
        photo.date = date
        source.mainContext.insert(photo)
        try source.mainContext.save()

        let archive = try JSONEncoder().encode(TrainingBackup(source.mainContext))
        let backup = try JSONDecoder().decode(TrainingBackup.self, from: archive)
        let target = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        XCTAssertEqual(try backup.merge(into: target.mainContext), 1)
        let restored = try XCTUnwrap(target.mainContext.fetch(FetchDescriptor<ProgressPhoto>()).first)
        XCTAssertEqual(restored.date, date)
        XCTAssertEqual(restored.imageData, data)
    }

    @MainActor
    func testBackupCanBeRestoredTwiceWithoutReplacingLocalRecords() throws {
        func store() throws -> ModelContainer {
            let schema = TrainingStore.currentSchema
            return try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        }
        let source = try store()
        source.mainContext.insert(WeighIn(kilograms: 70))
        source.mainContext.insert(CustomExercise(name: "  Garage row  "))
        let template = try TrainingPlan(title: "Pull", programme: "PPL", weekday: 3, items: [PlanMovement(name: "Row")])
        source.mainContext.insert(template)
        source.mainContext.insert(try template.session())
        source.mainContext.insert(BodyMeasurement(site: "Waist", value: 80))
        source.mainContext.insert(OneRepMax(exerciseKey: "bench-press", exerciseName: "Barbell Bench Press", date: .now, kilograms: 110))
        try source.mainContext.save()
        let suite = "next-set-backup-test-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(PhysiquePhase.bulk.rawValue, forKey: PhysiquePhase.preference)
        defaults.set(85.5, forKey: PhysiquePhase.targetPreference)
        defaults.set(TargetTextColour.violet.rawValue, forKey: TargetTextColour.preference)
        defaults.set(DayTileSize.large.rawValue, forKey: DayTileSize.preference)
        defaults.set(188.0, forKey: BodyMassIndex.heightPreference)
        let bytes = try JSONEncoder().encode(TrainingBackup(source.mainContext, defaults: defaults))
        defaults.removePersistentDomain(forName: suite)
        let archive = try JSONDecoder().decode(TrainingBackup.self, from: bytes)
        let destination = try store()
        XCTAssertEqual(try archive.merge(into: destination.mainContext, defaults: defaults), 6)
        XCTAssertNil(defaults.string(forKey: PhysiquePhase.preference))
        let weight = try XCTUnwrap(destination.mainContext.fetch(FetchDescriptor<WeighIn>()).first)
        weight.kilograms = 72
        try destination.mainContext.save()
        XCTAssertEqual(try archive.merge(into: destination.mainContext, restoringPreferences: true, defaults: defaults), 0)
        XCTAssertEqual(defaults.string(forKey: PhysiquePhase.preference), PhysiquePhase.bulk.rawValue)
        XCTAssertEqual(defaults.double(forKey: PhysiquePhase.targetPreference), 85.5)
        XCTAssertEqual(defaults.double(forKey: BodyMassIndex.heightPreference), 188)
        XCTAssertEqual(defaults.string(forKey: TargetTextColour.preference), "Violet")
        XCTAssertEqual(defaults.string(forKey: DayTileSize.preference), "Large")
        XCTAssertEqual(weight.kilograms, 72)
        XCTAssertEqual(try destination.mainContext.fetch(FetchDescriptor<OneRepMax>()).first?.kilograms, 110)

        var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        XCTAssertEqual(try destination.mainContext.fetch(FetchDescriptor<CustomExercise>()).first?.key, "custom:garage row")
        XCTAssertTrue(CustomExercise.canSave("Garage row"))
        XCTAssertFalse(CustomExercise.canSave("  "))
        XCTAssertFalse(CustomExercise.canSave("Barbell Bench Press"))

        legacy["version"] = 3
        legacy.removeValue(forKey: "customExerciseNames")
        legacy.removeValue(forKey: "preferences")
        let legacyArchive = try JSONDecoder().decode(TrainingBackup.self, from: JSONSerialization.data(withJSONObject: legacy))
        let empty = try store()
        XCTAssertEqual(try legacyArchive.merge(into: empty.mainContext), 5)
    }
}
