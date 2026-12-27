import XCTest
@testable import TrainingLog

final class NextSetTests: XCTestCase {
    func testTargetAtSelectedLoadAndSetPosition() {
        var lift = WorkoutExercise(name: "Bench", sets: [LoggedSet(weight: "80")], lowerReps: 8, upperReps: 12)
        let history = SetHistory(lastAtLoad: [0: [80: 10, 85: 13], 1: [80: 12]])
        XCTAssertEqual(ProgrammeEntry.target(lift, index: 0, history: history), 11)
        lift.sets[0].weight = "85"
        XCTAssertEqual(ProgrammeEntry.target(lift, index: 0, history: history), 14, "One more, past the top of the range")
        lift.sets[0].weight = "90"
        XCTAssertEqual(ProgrammeEntry.target(lift, index: 0, history: history), 8)
        lift.sets[0].weight = "80"
        lift.isDeload = true
        XCTAssertEqual(ProgrammeEntry.target(lift, index: 0, history: history), 8)
    }

    /// Always one more than last time at that weight, wherever that is in the range (owner decision, 27 December 2026).
    func testTargetIsOneMoreThanLastTimeWhateverTheRange() {
        var curl = WorkoutExercise(name: "Curl", sets: [LoggedSet(weight: "20")], lowerReps: 10, upperReps: 14)
        for (last, target) in [(11, 12), (14, 15), (16, 17), (8, 9)] {
            // The best is higher, and doesn't count.
            let history = SetHistory(bestAtLoad: [0: [20: 30]], lastAtLoad: [0: [20: last]])
            XCTAssertEqual(ProgrammeEntry.target(curl, index: 0, history: history), target)
        }
        XCTAssertEqual(ProgrammeEntry.target(curl, index: 0, history: SetHistory()), 10, "Never done at this weight")
        curl.isDeload = true
        XCTAssertEqual(ProgrammeEntry.target(curl, index: 0, history: SetHistory(lastAtLoad: [0: [20: 14]])), 10)
    }

    func testDraftIsIsolatedAndMatchesStableMovementAfterReorder() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let day = UUID(), other = UUID()
        let bench = PlanMovement(name: "Bench"), row = PlanMovement(name: "Row")
        let entry = WorkoutExercise(name: bench.name, sets: [LoggedSet(weight: "82,")])
        try DayEntryDraft(movements: [bench.id: entry], saveLoads: true).store(for: day, defaults: defaults)
        XCTAssertNil(DayEntryDraft.read(for: other, defaults: defaults))
        var entries = [WorkoutExercise(name: row.name), WorkoutExercise(name: bench.name, sets: [LoggedSet()])]
        let draft = try XCTUnwrap(DayEntryDraft.read(for: day, defaults: defaults))
        draft.apply(to: &entries, plan: [row, bench])
        XCTAssertEqual(entries[1].sets.first?.weight, "82,")
        XCTAssertTrue(ProgrammeEntry.completed(entries, at: .now).isEmpty)
        DayEntryDraft.clear(day, defaults: defaults)
        XCTAssertNil(DayEntryDraft.read(for: day, defaults: defaults))
    }

    func testChartSelectionAtEdgesAndSharedDate() {
        let start = Date(timeIntervalSince1970: 0), end = start.addingTimeInterval(172800)
        let a = InspectionPoint(date: start, value: 100, label: "Bench")
        let b = InspectionPoint(date: end, value: 160, label: "Squat")
        let c = InspectionPoint(date: end, value: 180, label: "Deadlift")
        let points = [a, b, c]
        XCTAssertEqual(InspectionPoint.nearest(in: points, date: .distantPast, value: 180), [a])
        XCTAssertEqual(InspectionPoint.nearest(in: points, date: .distantFuture, value: 179), [c])
        XCTAssertEqual(InspectionPoint.nearest(in: [b], date: start, value: 0), [b])
    }
}

extension NextSetTests {
    func testAppearanceAndHeightRecoverAfterDefaultsAreCleared() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let url = directory.appendingPathComponent("preferences.plist")
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        defaults.set("Ocean", forKey: "nextSetAccent")
        defaults.set("Large", forKey: DayTileSize.preference)
        defaults.set("Amber", forKey: TargetTextColour.preference)
        defaults.set(190.5, forKey: BodyMassIndex.heightPreference)
        try SavedCustomisation.recover(defaults, from: url)
        defaults.set("Small", forKey: DayTileSize.preference)
        try SavedCustomisation.save(defaults, to: url)
        defaults.removePersistentDomain(forName: suite)
        try SavedCustomisation.recover(defaults, from: url)
        XCTAssertEqual(defaults.string(forKey: "nextSetAccent"), "Ocean")
        XCTAssertEqual(defaults.string(forKey: TargetTextColour.preference), "Amber")
        XCTAssertEqual(defaults.string(forKey: DayTileSize.preference), "Small")
        XCTAssertEqual(defaults.double(forKey: BodyMassIndex.heightPreference), 190.5)
    }

    /// iOS can start the app before the phone is unlocked, when every setting looks unset. Changing
    /// any setting in that state used to rewrite the settings file without the height.
    func testChangingAnotherSettingNeverDropsTheSavedHeight() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let url = directory.appendingPathComponent("preferences.plist")
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        defaults.set(182.0, forKey: BodyMassIndex.heightPreference)
        try SavedCustomisation.save(defaults, to: url)
        defaults.removePersistentDomain(forName: suite)
        defaults.set("Ocean", forKey: SettingKey.accent)
        try SavedCustomisation.save(defaults, to: url)
        try SavedCustomisation.recover(defaults, from: url)
        XCTAssertEqual(defaults.double(forKey: BodyMassIndex.heightPreference), 182)
        XCTAssertEqual(defaults.string(forKey: SettingKey.accent), "Ocean")

        // A height changed since the file was written is newer, so the file must not replace it.
        defaults.set(183.0, forKey: BodyMassIndex.heightPreference)
        try SavedCustomisation.recover(defaults, from: url)
        XCTAssertEqual(defaults.double(forKey: BodyMassIndex.heightPreference), 183)
        XCTAssertEqual(try SavedCustomisation.stored(at: url)[BodyMassIndex.heightPreference] as? Double, 183)
    }

    func testAnUnreadableSettingsFileIsNotReplaced() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        // A folder in the file's place can't be read, like a file on a locked phone.
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: url)
        }
        defaults.set("Ocean", forKey: SettingKey.accent)
        XCTAssertThrowsError(try SavedCustomisation.save(defaults, to: url))
        XCTAssertThrowsError(try SavedCustomisation.recover(defaults, from: url))
        XCTAssertEqual(defaults.string(forKey: SettingKey.accent), "Ocean")
    }

    func testSettingsStoredUnderTheFirstNameMoveToTheNewOne() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let url = directory.appendingPathComponent("preferences.plist")
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // The file from 2.1 has a height. The settings have the rest, one of them already moved.
        let old: [String: Any] = ["knurlmarkHeightCentimetres": 182.0, "knurlmarkAccent": "Mint"]
        try PropertyListSerialization.data(fromPropertyList: old, format: .binary, options: 0).write(to: url)
        defaults.set("Dark", forKey: "knurlmarkAppearance")
        defaults.set(true, forKey: "knurlmarkSecretMode")
        defaults.set(80.0, forKey: "knurlmarkTargetWeight")
        defaults.set("Violet", forKey: "knurlmarkAccent")
        defaults.set("Ocean", forKey: SettingKey.accent)

        try SavedCustomisation.recover(defaults, from: url)
        XCTAssertEqual(defaults.double(forKey: BodyMassIndex.heightPreference), 182)
        XCTAssertEqual(defaults.string(forKey: SettingKey.appearance), "Dark")
        XCTAssertTrue(defaults.bool(forKey: SecretMode.preference))
        XCTAssertEqual(defaults.double(forKey: PhysiquePhase.targetPreference), 80)
        XCTAssertEqual(defaults.string(forKey: SettingKey.accent), "Ocean")
        for ending in SettingKey.renamed { XCTAssertNil(defaults.object(forKey: "knurlmark" + ending), ending) }
        XCTAssertFalse(try SavedCustomisation.stored(at: url).keys.contains { $0.hasPrefix("knurlmark") })

        // Every renamed setting is one the app still reads.
        let used = Set(SavedCustomisation.keys)
        for ending in SettingKey.renamed { XCTAssertTrue(used.contains("nextSet" + ending), ending) }
    }
}

extension NextSetTests {
    func testDecodedPayloadCacheUsesExactBytes() throws {
        let cache = DecodedPayloadCache<[Int]>()
        XCTAssertEqual(try cache.decode(Data("[1,2]".utf8)), [1, 2])
        XCTAssertEqual(try cache.decode(Data("[3,4]".utf8)), [3, 4])
        XCTAssertThrowsError(try cache.decode(Data("broken".utf8)))
        XCTAssertEqual(try cache.decode(Data("[1,2]".utf8)), [1, 2])
    }
}
