import XCTest
@testable import TrainingLog

final class CustomisationTests: XCTestCase {
    func testMissingAndUnknownSettingsFallBackToDefaults() throws {
        let json = #"{"theme":"Neon","weeklyGoal":40,"homeCards":[{"card":"allDays","on":false}],"formula":"Brzycki"}"#
        let settings = try JSONDecoder().decode(CustomSettings.self, from: Data(json.utf8))
        XCTAssertEqual(settings.theme, .original)
        XCTAssertEqual(settings.weeklyGoal, 14)
        XCTAssertEqual(settings.formula, .brzycki)
        XCTAssertEqual(settings.homeCards.first?.card, .allDays)
        XCTAssertEqual(settings.homeCards.first?.on, false)
        XCTAssertEqual(Set(settings.homeCards.map(\.card)), Set(HomeCard.allCases))
        XCTAssertTrue(settings.showLast)
        XCTAssertEqual(settings.lifts.map(\.key), ["squat", "bench-press", "deadlift"])
        let again = try JSONDecoder().decode(CustomSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(again, settings)
    }

    func testOneRepMaxFormulas() throws {
        let sets = [LoggedSet(weight: "100", reps: "5", completedAt: .now)]
        let point = StrengthPoint(id: UUID(), date: .now, sets: sets)
        XCTAssertEqual(try XCTUnwrap(point.estimatedMax), 116.667, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(point.brzyckiMax), 112.5, accuracy: 0.001)
        XCTAssertEqual(OneRMFormula.average.value(epley: 116, brzycki: 112), 114)
        XCTAssertEqual(OneRMFormula.brzycki.value(epley: 100, brzycki: nil), 100)
        XCTAssertEqual(SummaryValues(sets: sets).brzyckiMax, point.brzyckiMax)
    }

    func testDayStylesStartFromTheDayName() {
        XCTAssertEqual(DayStyle.automatic(for: "Push A").colour, .orange)
        XCTAssertEqual(DayStyle.automatic(for: "Pull B").colour, .blue)
        XCTAssertEqual(DayStyle.automatic(for: "Legs").colour, .green)
        XCTAssertEqual(DayStyle.automatic(for: "Arms").colour, .grey)
    }

    func testBackupPreferencesCarryTheNewSettings() throws {
        let suite = "customisation-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var settings = CustomSettings()
        settings.theme = .iron
        settings.weeklyGoal = 5
        defaults.set(try JSONEncoder().encode(settings), forKey: Appearance.key)
        let preferences = TrainingBackup.Preferences(defaults)
        let copy = try JSONDecoder().decode(TrainingBackup.Preferences.self, from: JSONEncoder().encode(preferences))
        let target = try XCTUnwrap(UserDefaults(suiteName: suite + "-restore"))
        defer { target.removePersistentDomain(forName: suite + "-restore") }
        copy.restore(to: target, trial: false)
        XCTAssertEqual(Appearance.load(target), settings)
    }

    func testBackupCarriesEveryAppearanceSettingAndTheReminder() throws {
        let suite = "every-setting-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let target = try XCTUnwrap(UserDefaults(suiteName: suite + "-restore"))
        defer {
            defaults.removePersistentDomain(forName: suite)
            target.removePersistentDomain(forName: suite + "-restore")
        }
        let values: [String: Any] = [
            SettingKey.appearance: "Dark", SettingKey.accent: "Custom", TargetTextColour.preference: "Violet",
            DayTileSize.preference: "Large", BodyMassIndex.heightPreference: 182.0, SettingKey.appIcon: "Original",
            SettingKey.selectedExercise: "bench-press", SecretMode.preference: true, TrainingReminder.enabledKey: true,
            TrainingReminder.hourKey: 6, TrainingReminder.minuteKey: 45, TrainingReminder.dayKey: 2
        ]
        for (key, value) in values { defaults.set(value, forKey: key) }
        var settings = CustomSettings()
        settings.theme = .dusk
        settings.customAccent = "#12AB34"
        settings.corners = .round
        settings.dayStyles = [UUID().uuidString: DayStyle(colour: .pink, icon: "flame.fill")]
        settings.homeCards.reverse()
        settings.week = WeekSchedule(on: true, days: [2: UUID(), 6: UUID()])
        defaults.set(try JSONEncoder().encode(settings), forKey: Appearance.key)

        let bytes = try JSONEncoder().encode(TrainingBackup.Preferences(defaults))
        let copy = try JSONDecoder().decode(TrainingBackup.Preferences.self, from: bytes)
        XCTAssertTrue(copy.valid)
        copy.restore(to: target, trial: false)
        for (key, value) in values {
            XCTAssertEqual(target.object(forKey: key) as? NSObject, value as? NSObject, key)
        }
        XCTAssertEqual(Appearance.load(target), settings)

        // A backup from 2.1 has none of the newer settings, so restoring it leaves them alone.
        var older = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        for key in ["secretMode", "appIcon", "selectedExercise", "reminder"] {
            XCTAssertNotNil(older.removeValue(forKey: key), key)
        }
        target.set(9, forKey: TrainingReminder.hourKey)
        try JSONDecoder().decode(TrainingBackup.Preferences.self, from: JSONSerialization.data(withJSONObject: older))
            .restore(to: target, trial: false)
        XCTAssertEqual(target.integer(forKey: TrainingReminder.hourKey), 9)
        XCTAssertEqual(target.string(forKey: SettingKey.appIcon), "Original")
    }

    /// Next Set 2 sits beside Next Set, so it mustn't bring over a second reminder.
    /// Signed with the certificate's own app ID, this app has taken Next Set's place, so it sends weigh-ins again.
    func testTakingNextSetsPlaceEndsTheTrialLimits() {
        XCTAssertFalse(AppEdition.isBeside(trial: true, signing: .matches))
        XCTAssertTrue(AppEdition.isBeside(trial: true, signing: .differs))
        XCTAssertTrue(AppEdition.isBeside(trial: true, signing: .unknown))
        XCTAssertFalse(AppEdition.isBeside(trial: false, signing: .differs))
        XCTAssertEqual(HealthWeights.sendsByDefault, !AppEdition.isBesideNextSet)
    }

    func testRestoringIntoTheTrialAppLeavesOutWhatWouldClash() throws {
        XCTAssertTrue(AppEdition.isTrial, "project.yml sets the edition")
        let suite = "trial-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let target = try XCTUnwrap(UserDefaults(suiteName: suite + "-restore"))
        defer {
            defaults.removePersistentDomain(forName: suite)
            target.removePersistentDomain(forName: suite + "-restore")
        }
        defaults.set(true, forKey: TrainingReminder.enabledKey)
        defaults.set(6, forKey: TrainingReminder.hourKey)
        defaults.set("Original", forKey: SettingKey.appIcon)
        defaults.set(true, forKey: BackupSetting.on)
        defaults.set(182.0, forKey: BodyMassIndex.heightPreference)
        var settings = CustomSettings()
        settings.theme = .iron
        settings.oldTracker = true
        defaults.set(try JSONEncoder().encode(settings), forKey: Appearance.key)

        TrainingBackup.Preferences(defaults).restore(to: target)
        XCTAssertFalse(target.bool(forKey: TrainingReminder.enabledKey))
        XCTAssertFalse(target.bool(forKey: BackupSetting.on))
        XCTAssertNil(target.string(forKey: SettingKey.appIcon))
        XCTAssertEqual(target.double(forKey: BodyMassIndex.heightPreference), 182)
        XCTAssertEqual(Appearance.load(target).theme, .iron)
        XCTAssertFalse(Appearance.load(target).oldTracker)
    }

    /// Versions before 4.2 refuse a whole backup if they don't know a colour in it.
    func testABackupWithNewColoursStillOpensInEarlierVersions() throws {
        let accents: Set = ["Original", "Mint", "Ocean", "Violet", "Amber", "Pink", "Orange", "Red", "Custom"]
        let targets: Set = ["Green", "Blue", "Ocean", "Violet", "Amber", "Primary text", "Red"]
        let suite = "colours-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        func check(_ key: String, _ value: String) throws {
            defaults.set(value, forKey: key)
            let data = try JSONEncoder().encode(TrainingBackup.Preferences(defaults))
            let written = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            XCTAssertTrue(accents.contains(written["accent"] as? String ?? ""), value)
            XCTAssertTrue(targets.contains(written["targetTextColour"] as? String ?? ""), value)
            let copy = try JSONDecoder().decode(TrainingBackup.Preferences.self, from: data)
            XCTAssertTrue(copy.valid)
            defaults.removeObject(forKey: key)
            copy.restore(to: defaults)
            XCTAssertEqual(defaults.string(forKey: key), value)
        }
        for accent in AccentChoice.allCases { try check(SettingKey.accent, accent.rawValue) }
        for target in TargetTextColour.allCases { try check(TargetTextColour.preference, target.rawValue) }
    }

    func testPickedColoursAreKeptBesideABuiltInOne() throws {
        var settings = CustomSettings()
        settings.pickHighlight("#A93271")
        XCTAssertEqual(settings.highlight, .pink, "What an earlier version shows")
        XCTAssertEqual(settings.pickedHighlight, PickedColour(hex: "#A93271"))
        var lift = settings.lifts[0]
        lift.pick("#9A4B01")
        settings.lifts[0] = lift
        XCTAssertEqual(lift.colour, .orange)
        var day = DayStyle.automatic(for: "Pull")
        day.pick("#FFFFFF")
        settings.dayStyles = ["day": day]
        settings.pickedTarget = PickedColour(hex: "#123456", on: false)
        settings.raisesMaxes = true
        let data = try JSONEncoder().encode(settings)
        XCTAssertEqual(try JSONDecoder().decode(CustomSettings.self, from: data), settings)

        settings.choose(HighlightChoice.gold)
        XCTAssertEqual(settings.highlight, .gold)
        XCTAssertNil(settings.pickedHighlight?.shown)
        XCTAssertEqual(settings.pickedHighlight?.hex, "#A93271", "Kept to go back to")
        settings.lifts[0].choose(.blue)
        XCTAssertFalse(settings.lifts[0].usesPicked)
        XCTAssertEqual(settings.lifts[0].picked?.hex, "#9A4B01")

        // Settings from before 4.4 have none of these.
        let before = #"{"highlight":"Teal","dayStyles":{"a":{"colour":"red","icon":"star.fill"}},"lifts":[{"key":"ohp","name":"Press","colour":"pink"}]}"#
        let old = try JSONDecoder().decode(CustomSettings.self, from: Data(before.utf8))
        XCTAssertEqual(old.highlight, .teal)
        XCTAssertNil(old.pickedHighlight)
        XCTAssertEqual(old.dayStyles["a"]?.colour, .red)
        XCTAssertEqual(old.lifts.map(\.key), ["ohp"])
        XCTAssertFalse(old.raisesMaxes)
    }

    func testTheClosestBuiltInColourIsFound() {
        for colour in DayColour.allCases {
            XCTAssertEqual(DayColour.nearest(to: colour.hexes.0), colour)
            XCTAssertEqual(DayColour.nearest(to: colour.hexes.1), colour)
        }
        XCTAssertEqual(TargetTextColour.nearest(to: 0xFFFFFF), .primary)
    }

    /// Every icon offered in Look and feel has to be in the app, or iOS refuses the change.
    @MainActor func testEveryAppIconIsInTheAppWithItsPicture() throws {
        let icons = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "CFBundleIcons") as? [String: Any])
        let alternates = try XCTUnwrap(icons["CFBundleAlternateIcons"] as? [String: Any])
        XCTAssertEqual(Set(alternates.keys), Set(AppIconChoice.allCases.compactMap(\.alternateName)))
        for choice in AppIconChoice.allCases { XCTAssertNotNil(UIImage(named: choice.picture), choice.rawValue) }
    }

    func testAppIconNamesKeepOldBackupsWorking() {
        XCTAssertEqual(AppIconChoice.ring.rawValue, "Blue ring")
        XCTAssertNil(AppIconChoice.ring.alternateName)
        XCTAssertEqual(AppIconChoice.original.rawValue, "Original")
        XCTAssertEqual(AppIconChoice.original.alternateName, "AppIconOriginal")
        XCTAssertEqual(Set(AppIconChoice.allCases.map(\.picture)).count, AppIconChoice.allCases.count)
    }

    func testCompletedSetsReadOnOneLine() {
        func sets(_ values: [(String, String)], _ metric: ExerciseMetric? = nil) -> [LoggedSet] {
            values.map { LoggedSet(weight: $0.0, reps: $0.1, completedAt: .now, metric: metric) }
        }
        XCTAssertEqual(WorkoutExercise(name: "Squat", sets: sets([("120", "8"), ("120", "7"), ("110", "6")])).setsLine,
                       "120 kg × 8, 7, then 110 kg × 6")
        XCTAssertEqual(WorkoutExercise(name: "Dips", sets: sets([("", "10"), ("", "8")], .bodyweight), metric: .bodyweight).setsLine,
                       "10, 8 reps")
        XCTAssertEqual(WorkoutExercise(name: "Squat", sets: []).setsLine, "")
        XCTAssertEqual(WorkoutExercise(name: "Pull-Up", sets: sets([("22.5", "9"), ("22.5", "8")], .assisted), metric: .assisted).setsLine,
                       "22.5 kg assistance × 9, 8")
    }
}
