import XCTest
import SwiftData
@testable import TrainingLog

/// How big a year of heavy training gets. The sizes are printed as SPEED lines, which the build keeps.
@MainActor
final class YearOfRecordsTests: XCTestCase {
    private static let lifts: [(name: String, load: Double)] = [
        ("Barbell Bench Press", 85), ("Barbell Overhead Press", 45), ("Incline Dumbbell Press", 32.5), ("Cable Fly", 17.5),
        ("Lateral Raise", 10), ("Triceps Pushdown", 30), ("Overhead Triceps Extension", 25)
    ]

    /// Five workouts a week with seven exercises and 27 sets each, a weigh-in every day,
    /// five body measurements a month and 24 1RMs a year.
    private func fill(_ context: ModelContext, years: Int) throws {
        let start = Date(timeIntervalSince1970: 1_600_000_000)
        let plans = try (0..<5).map { day in
            try TrainingPlan(title: "Day \(day + 1)", programme: "Five days", weekday: 0, items: Self.lifts.map {
                PlanMovement(name: "\($0.name) \(day + 1)", sets: 4, lower: 6, upper: 10)
            })
        }
        plans.forEach { context.insert($0) }
        let items = try plans.map { try $0.items() }
        for index in 0..<(260 * years) {
            let session = WorkoutSession()
            session.startedAt = start.addingTimeInterval(Double(index / 5 * 7 + index % 5) * 86_400)
            var time = session.startedAt
            session.notes = index % 3 == 0 ? "Slept well, and the last sets moved quickly." : ""
            try session.replaceExercises(items[index % 5].enumerated().map { place, item in
                var exercise = item.exercise(planID: plans[index % 5].id)
                if index % 4 == 0 && place < 2 { exercise.notes = "Elbows in, pause at the bottom" }
                // The first exercise has two warm-ups and the next one has one, and then four working sets.
                let warmUps = place == 0 ? 2 : place == 1 ? 1 : 0
                let working = place < 3 ? 4 : 3
                exercise.sets = (0..<(warmUps + working)).map { row in
                    time = time.addingTimeInterval(173.25)
                    let load = Self.lifts[place].load + Double(index / 20) * 1.25
                    return LoggedSet(weight: (row < warmUps ? 20 : load).kilogramText, reps: "\(6 + (index + row) % 5)",
                                     kind: row < warmUps ? .warmUp : .working, completedAt: time,
                                     programmeSetIndex: row < warmUps ? nil : row - warmUps, rir: row < warmUps ? nil : 2)
                }
                return exercise
            })
            session.finishedAt = time
            context.insert(session)
        }
        for day in 0..<(365 * years) {
            context.insert(WeighIn(kilograms: 82 + Double(day % 13) / 10, recordedAt: start.addingTimeInterval(Double(day) * 86_400)))
        }
        for _ in 0..<(60 * years) { context.insert(BodyMeasurement(site: "Upper arm", value: 38.5)) }
        for index in 0..<(24 * years) {
            context.insert(OneRepMax(exerciseKey: "bench-press", exerciseName: "Barbell Bench Press",
                                     date: start.addingTimeInterval(Double(index) * 1_296_000), kilograms: 100 + Double(index)))
        }
        try context.save()
    }

    @MainActor
    func testAYearFitsInASmallBackup() throws {
        let schema = TrainingStore.currentSchema
        let store = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        let context = ModelContext(store)
        try fill(context, years: 1)
        let backup = try TrainingBackup(context, includePhotos: false)
        try backup.validate(against: .init(context), photoIDs: [])
        XCTAssertEqual(backup.workouts.count, 260)
        XCTAssertEqual(backup.workouts.flatMap(\.exercises).reduce(0) { $0 + $1.sets.count }, 7_020)
        // It is about 1.5 MB. The largest backup without photos that the app will make or read is 256 MB.
        XCTAssertLessThan(try JSONEncoder().encode(backup).count, 3 * 1024 * 1024)
    }

    /// The real database on disk, with its copies of the workouts, and the real backup file both ways.
    @MainActor
    func testAYearOnDiskAndBack() throws {
        let folder = try BackupArchive.workspace()
        defer { try? FileManager.default.removeItem(at: folder) }
        let schema = TrainingStore.currentSchema
        for years in [1, 5] {
            let home = folder.appendingPathComponent("\(years)")
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
            let store = try ModelContainer(for: schema, configurations: [
                ModelConfiguration(schema: schema, url: home.appendingPathComponent("year.store"), cloudKitDatabase: .none)
            ])
            try fill(ModelContext(store), years: years)
            try WorkoutSetIndex.backfill(store)
            let disk = try FileManager.default.contentsOfDirectory(at: home, includingPropertiesForKeys: [.fileSizeKey])
                .reduce(0) { $0 + (try $1.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) }

            var clock = Date.now
            let file = try BackupArchive.export(from: store, into: home, passphrase: nil)
            let export = Date.now.timeIntervalSince(clock)
            let bytes = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0

            let empty = try ModelContainer(for: schema, configurations: [
                ModelConfiguration(schema: schema, url: home.appendingPathComponent("restored.store"), cloudKitDatabase: .none)
            ])
            clock = .now
            _ = try BackupArchive.restore(file, to: empty, passphrase: nil, preferences: false, directory: home)
            let restore = Date.now.timeIntervalSince(clock)
            let context = ModelContext(empty)
            XCTAssertEqual(try context.fetchCount(FetchDescriptor<WorkoutSession>()), 260 * years)
            XCTAssertEqual(try context.fetchCount(FetchDescriptor<WeighIn>()), 365 * years)
            XCTAssertEqual(try WorkoutSetIndex.mismatches(in: context), [])
            // Five years took 12 minutes when every workout first looked for copies of itself.
            XCTAssertLessThan(restore, 120)
            print(String(format: "SPEED disk years=%d databaseBytes=%d backupBytes=%d export=%.2fs restore=%.2fs",
                         years, disk, bytes, export, restore))
        }
    }
}
