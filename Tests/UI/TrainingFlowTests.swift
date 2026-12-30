import XCTest

/// Walks through the app as the owner would, on an iPhone simulator with its own database.
final class TrainingFlowTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("These tests use an isolated iPhone simulator store.")
        #else
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment["TRAINING_LOG_UI_TEST_ID"] = UUID().uuidString
        app.launchEnvironment["TRAINING_LOG_DASHBOARD_TEST_DATA"] = "1"
        app.launch()
        XCTAssertTrue(app.buttons["home.settings"].waitForExistence(timeout: 20))
        #endif
    }

    override func tearDown() {
        if testRun?.failureCount ?? 0 > 0 {
            let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            picture.name = "When it failed"
            picture.lifetime = .keepAlways
            add(picture)
            let words = XCTAttachment(string: app.debugDescription)
            words.name = "What was on the screen"
            words.lifetime = .keepAlways
            add(words)
        }
        XCUIDevice.shared.appearance = .light
        super.tearDown()
    }

    /// The app icon that opens onto Home is off in the other tests. It has to get out of the way by itself.
    func testTheOpeningLeadsToHome() {
        app.terminate()
        app.launchEnvironment["TRAINING_LOG_UI_TEST_OPENING"] = "1"
        app.launch()
        let settings = app.buttons["home.settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 20))
        settings.tap()
        XCTAssertTrue(button(startingWith: "Look and feel").waitForExistence(timeout: 6))
    }

    // MARK: Helpers

    private func relaunch() {
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["home.settings"].waitForExistence(timeout: 20))
    }

    /// Scrolls until the element can be tapped.
    @discardableResult
    private func reveal(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        _ = element.waitForExistence(timeout: 4)
        for _ in 0..<8 where !(element.exists && element.isHittable) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(element.exists && element.isHittable, "Couldn’t reach \(element)", file: file, line: line)
        return element
    }

    private func openSettings(_ row: String) {
        app.buttons["home.settings"].tap()
        reveal(button(startingWith: row)).tap()
    }

    /// Types over whatever a field holds.
    private func retype(_ field: XCUIElement, _ text: String) {
        XCTAssertTrue(field.waitForExistence(timeout: 6))
        field.tap()
        let old = (field.value as? String ?? "").count
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old) + text)
        // A slow Mac can still give the value from before the typing.
        let typed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", text), object: field)
        _ = XCTWaiter.wait(for: [typed], timeout: 6)
        XCTAssertEqual(field.value as? String, text)
    }

    private func back() { app.navigationBars.buttons.element(boundBy: 0).tap() }

    private func button(startingWith text: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", text)).firstMatch
    }

    private func text(containing text: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    /// Rows whose text is read out together aren't always a plain text element.
    private func anything(containing text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    private func waitUntilGone(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 6), .completed, file: file, line: line)
    }

    private func screenshot(_ title: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = title
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    // MARK: Tests

    func testDaySavesSetsKeepsUnfinishedOnesAndUpdatesHomeAndStats() {
        screenshot("Home")
        XCTAssertTrue(reveal(app.buttons["programme.day.Push day"]).label.contains("Not done yet"))
        app.buttons["programme.day.Push day"].tap()
        let load = app.textFields["day.load.0"].firstMatch
        let reps = app.textFields["day.reps.0"].firstMatch
        XCTAssertTrue(load.waitForExistence(timeout: 6))
        XCTAssertEqual(load.value as? String, "85")
        screenshot("Logging")
        reps.tap()
        reps.typeText("9")
        app.buttons["Done"].firstMatch.tap()

        // Closing the app part-way through keeps what was typed.
        relaunch()
        reveal(app.buttons["programme.day.Push day"]).tap()
        XCTAssertTrue(reps.waitForExistence(timeout: 6))
        XCTAssertEqual(reps.value as? String, "9")
        XCTAssertTrue(app.buttons["day.saveWaiting"].exists, "A set left behind can still be saved")
        app.buttons["day.tick.0"].firstMatch.tap()
        let done = app.buttons["Set 1 saved"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 6))
        XCTAssertTrue(anything(containing: "85 kg × 9").exists)
        screenshot("Set-saved")

        // Correcting it, then deleting it and changing my mind.
        app.buttons["day.saved.0"].firstMatch.tap()
        reps.tap()
        reps.typeText(XCUIKeyboardKey.delete.rawValue + "8")
        XCTAssertEqual(reps.value as? String, "8")
        app.buttons["day.saveSet"].firstMatch.tap()
        XCTAssertTrue(anything(containing: "Changed 85 kg × 9 to 85 kg × 8").waitForExistence(timeout: 6))
        screenshot("Undo bar")
        app.buttons["day.undo"].tap()
        XCTAssertTrue(app.buttons["day.saved.0"].firstMatch.waitForExistence(timeout: 6))
        XCTAssertTrue(anything(containing: "85 kg × 9").exists)
        done.tap()
        XCTAssertTrue(app.buttons["day.deleteSet"].firstMatch.waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["day.saveSet"].exists, "The keyboard’s buttons only show with the keyboard")
        app.buttons["day.deleteSet"].firstMatch.tap()
        waitUntilGone(done)
        app.buttons["day.undo"].tap()
        XCTAssertTrue(done.waitForExistence(timeout: 6))

        // Home knows the day was logged, also after a restart.
        relaunch()
        // Push day is the last in the order, so the first one is next.
        XCTAssertTrue(app.buttons["Start Leg day"].waitForExistence(timeout: 6))
        let pushTile = reveal(app.buttons["programme.day.Push day"])
        XCTAssertFalse(pushTile.label.contains("Not done yet"), pushTile.label)
        pushTile.tap()
        XCTAssertTrue(done.waitForExistence(timeout: 6))

        app.tabBars.buttons["Stats"].tap()
        app.buttons["stats.chooseExercise"].tap()
        let bench = app.buttons["stats.exercise.bench-press"]
        XCTAssertTrue(bench.waitForExistence(timeout: 6))
        bench.tap()
        app.buttons["stats.metric"].tap()
        let metric = app.buttons["Volume"]
        XCTAssertTrue(metric.waitForExistence(timeout: 6))
        metric.tap()
        XCTAssertTrue(app.buttons["Shown on the chart: Volume"].waitForExistence(timeout: 6))
        screenshot("Stats")
        reveal(button(startingWith: "All sets and notes")).tap()
        XCTAssertTrue(text(containing: "85 kg × 9").waitForExistence(timeout: 6))
        XCTAssertTrue(text(containing: "72.5 kg × 5").exists || app.cells.count > 5)
    }

    func testSwappingAndAddingExercisesForToday() {
        reveal(app.buttons["programme.day.Push day"]).tap()
        XCTAssertTrue(app.buttons["day.exerciseMenu"].firstMatch.waitForExistence(timeout: 6))
        app.buttons["day.addSet"].firstMatch.tap()
        let extra = anything(containing: "Extra set, today only")
        XCTAssertTrue(extra.waitForExistence(timeout: 4))
        screenshot("Extra set")
        // Added by mistake, so it's taken away again.
        reveal(app.buttons["day.removeSet"].firstMatch).tap()
        waitUntilGone(extra)
        XCTAssertFalse(app.buttons["day.removeSet"].exists, "The planned sets can’t be removed here")
        app.buttons["day.addSet"].firstMatch.tap()
        XCTAssertTrue(extra.waitForExistence(timeout: 4))
        app.buttons["day.exerciseMenu"].firstMatch.tap()
        app.buttons["Swap exercise"].tap()
        choose("Leg Press")
        XCTAssertTrue(anything(containing: "In place of").waitForExistence(timeout: 6))
        screenshot("Swapped")

        // It is still there when the day is opened again.
        relaunch()
        reveal(app.buttons["programme.day.Push day"]).tap()
        XCTAssertTrue(anything(containing: "In place of").waitForExistence(timeout: 6))
        reveal(app.buttons["day.addExercise"]).tap()
        choose("Leg Press")
        for _ in 0..<4 where !anything(containing: "Added · today only").exists { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(anything(containing: "Added · today only").exists)
    }

    /// Picks the first match in the exercise library, for today only.
    private func choose(_ name: String) {
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 6))
        search.tap()
        search.typeText(name)
        button(startingWith: "Add \(name)").tap()
        let today = app.buttons["Today only"]
        XCTAssertTrue(today.waitForExistence(timeout: 6))
        today.tap()
    }

    func testOldSetTracker() {
        app.buttons["home.settings"].tap()
        reveal(button(startingWith: "Logging")).tap()
        let old = app.switches["logging.oldTracker"].firstMatch
        XCTAssertTrue(old.waitForExistence(timeout: 6))
        old.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertEqual(old.value as? String, "1")
        relaunch()
        reveal(app.buttons["programme.day.Push day"]).tap()
        let reps = app.textFields["day.reps.0"].firstMatch
        XCTAssertTrue(reps.waitForExistence(timeout: 6))
        reps.tap()
        reps.typeText("9")
        app.buttons["Done"].firstMatch.tap()
        app.buttons["day.save"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["Set 1 saved"].firstMatch.waitForExistence(timeout: 6))
    }

    func testEditingReorderingAndDeletingProgramDays() {
        reveal(app.buttons["programme.day.Push day"]).tap()
        app.buttons["Edit day"].tap()
        XCTAssertTrue(app.navigationBars["Edit Push day"].waitForExistence(timeout: 6))
        // iOS 26 reads the row's remove control and its name together. iOS 18 keeps them apart.
        let row = NSPredicate(format: "label BEGINSWITH %@ OR label BEGINSWITH %@", "Barbell Bench Press", "Remove, Barbell Bench Press")
        reveal(app.buttons.matching(row).firstMatch).tap()
        let sets = app.steppers.matching(NSPredicate(format: "label BEGINSWITH %@", "Sets: 3")).firstMatch
        XCTAssertTrue(sets.waitForExistence(timeout: 6))
        sets.buttons["Increment"].tap()
        app.navigationBars["Barbell Bench Press"].buttons["Done"].tap()
        app.navigationBars["Edit Push day"].buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts["4 sets, 8–12 reps"].waitForExistence(timeout: 6))
        back()

        openSettings("Program days")
        let push = app.buttons["planner.edit.Push day"]
        let pull = app.buttons["planner.edit.Pull day"]
        XCTAssertTrue(push.waitForExistence(timeout: 6))
        XCTAssertGreaterThan(push.frame.minY, pull.frame.minY)
        push.press(forDuration: 1.2)
        app.buttons["Move up"].tap()
        let moved = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in push.frame.minY < pull.frame.minY }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [moved], timeout: 6), .completed)
        app.buttons["planner.edit.Leg day"].press(forDuration: 1.2)
        app.buttons["Delete day"].tap()
        app.alerts.buttons["Delete Leg day"].tap()
        waitUntilGone(app.buttons["planner.edit.Leg day"])

        relaunch()
        openSettings("Program days")
        XCTAssertTrue(push.waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["planner.edit.Leg day"].exists)
        XCTAssertLessThan(push.frame.minY, pull.frame.minY)
    }

    func testWeightChartAndCorrectingAWeighIn() {
        app.tabBars.buttons["Physique"].tap()
        let chart = app.descendants(matching: .any)["physique.weightChart"].firstMatch
        XCTAssertTrue(chart.waitForExistence(timeout: 6))
        screenshot("Physique")
        chart.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.45)).tap()
        let chosen = app.staticTexts["physique.selectedWeight"]
        XCTAssertTrue(chosen.waitForExistence(timeout: 5))
        let tapped = chosen.label
        // Sliding sideways moves along the graph. Swiping up on it scrolls the page.
        chart.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.45))
            .press(forDuration: 0.05, thenDragTo: chart.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.45)))
        XCTAssertNotEqual(chosen.label, tapped)
        let top = chart.frame.minY
        chart.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8))
            .press(forDuration: 0.05, thenDragTo: chart.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: -0.4)))
        XCTAssertLessThan(chart.frame.minY, top - 40)
        app.swipeDown()
        app.buttons["physique.averageDays"].tap()
        app.buttons["30 days"].tap()
        XCTAssertTrue(text(containing: "30-day average").waitForExistence(timeout: 6))

        reveal(button(startingWith: "Weight history")).tap()
        let entries = app.buttons.matching(identifier: "weight.history.entry")
        XCTAssertTrue(entries.firstMatch.waitForExistence(timeout: 6))
        entries.firstMatch.tap()
        let weight = app.textFields["Body weight in kilograms"]
        XCTAssertTrue(weight.waitForExistence(timeout: 6))
        XCTAssertEqual(weight.value as? String, "83.1")
        weight.tap()
        weight.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 4) + "82.5")
        app.buttons["weighIn.save"].tap()
        let corrected = entries.matching(NSPredicate(format: "label CONTAINS %@", "82.5 kg")).firstMatch
        XCTAssertTrue(corrected.waitForExistence(timeout: 6))
        corrected.swipeLeft()
        app.buttons["Delete"].tap()
        waitUntilGone(corrected)
        app.buttons["weight.undo"].tap()
        XCTAssertTrue(corrected.waitForExistence(timeout: 6))
    }

    func testHeightAndThemeSurviveARestart() {
        app.tabBars.buttons["Physique"].tap()
        let height = app.buttons["Height"]
        reveal(height).tap()
        retype(app.textFields["Height in centimetres"], "182.5")
        screenshot("Height")
        app.buttons["sheet.save"].tap()
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS %@", "182.5"), object: height)
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 6), .completed)
        // The zones each side of a BMI in the healthy range.
        XCTAssertTrue(anything(containing: "kg lighter").waitForExistence(timeout: 6))
        XCTAssertTrue(anything(containing: "kg heavier").exists)
        screenshot("BMI")

        app.tabBars.buttons["Home"].tap()
        app.buttons["home.settings"].tap()
        app.buttons["Look and feel"].tap()
        let iron = app.buttons["Iron theme"]
        XCTAssertTrue(iron.waitForExistence(timeout: 6))
        // The themes slide sideways.
        if !iron.isHittable { app.buttons["Midnight theme"].swipeLeft() }
        iron.tap()
        XCTAssertTrue(iron.isSelected)
        screenshot("Look and feel")

        relaunch()
        app.buttons["home.settings"].tap()
        app.buttons["Look and feel"].tap()
        XCTAssertTrue(iron.waitForExistence(timeout: 6))
        XCTAssertTrue(iron.isSelected)
        for _ in 0..<3 where !app.buttons["Original theme"].isHittable { iron.swipeRight() }
        app.buttons["Original theme"].tap()
        app.tabBars.buttons["Physique"].tap()
        XCTAssertEqual(reveal(height).value as? String, "182.5 centimetres")
    }

    func testComparePhotosShowsBothPictures() {
        app.tabBars.buttons["Physique"].tap()
        reveal(button(startingWith: "Compare photos")).tap()
        let pictures = app.images.matching(identifier: "Progress photo")
        let both = XCTNSPredicateExpectation(predicate: NSPredicate(format: "count == 2"), object: pictures)
        XCTAssertEqual(XCTWaiter.wait(for: [both], timeout: 8), .completed)
        app.buttons["Overlay"].tap()
        XCTAssertTrue(app.sliders["Overlay opacity"].waitForExistence(timeout: 6))
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "count == 2"), object: pictures)],
                                      timeout: 8), .completed)
        screenshot("Compare photos")
    }

    func testProgressForTheWeekAndMonth() {
        app.terminate()
        app.launchArguments += ["-nextSetAppearance", "Dark"]
        let targets = Data(#"{"quadriceps":10,"gluteus_maximus":2,"pectoralis_major":1}"#.utf8)
        app.launchArguments += ["-nextSetWeeklyMuscleTargets", "<" + targets.map { String(format: "%02x", $0) }.joined() + ">"]
        app.launch()
        let open = reveal(app.buttons["home.progress"])
        screenshot("Home progress")
        open.tap()
        XCTAssertTrue(app.navigationBars["Progress"].waitForExistence(timeout: 6))
        let period = app.staticTexts["progress.period"]
        XCTAssertTrue(period.waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts["Volume by day"].exists)
        screenshot("Week")
        let week = period.label
        app.buttons["Earlier week"].tap()
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label != %@", week), object: period)
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 6), .completed)
        app.buttons["Later week"].tap()
        let returned = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", week), object: period)
        XCTAssertEqual(XCTWaiter.wait(for: [returned], timeout: 6), .completed)
        reveal(button(startingWith: "Bench")).tap()
        XCTAssertTrue(text(containing: "kg × 5").waitForExistence(timeout: 6))
        back()

        let stalled = reveal(button(startingWith: "Squat has stayed at 100 kg × 5"))
        screenshot("Week, worth a look")
        XCTAssertTrue(stalled.label.contains("without an increase"), stalled.label)
        XCTAssertTrue(anything(containing: "Quadriceps").exists)
        reveal(button(startingWith: "All muscle groups"))
        screenshot("Week, lower half")
        for _ in 0..<6 where !app.buttons["Month"].firstMatch.isHittable { app.swipeDown() }
        app.buttons["Month"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Volume by month"].waitForExistence(timeout: 6))
        screenshot("Month")
        let photos = reveal(button(startingWith: "Compare progress photos"))
        screenshot("Month, lower half")
        photos.tap()
        XCTAssertTrue(app.navigationBars["Compare"].waitForExistence(timeout: 6))
    }

    func testBackupToAFolderAndCheckingIt() {
        app.terminate()
        app.launchEnvironment["TRAINING_LOG_UI_TEST_BACKUP_FOLDER"] = UUID().uuidString
        app.launch()
        let warning = app.buttons["home.backup"]
        XCTAssertTrue(warning.waitForExistence(timeout: 20))
        XCTAssertTrue(warning.label.contains("No backup yet"), warning.label)
        screenshot("Home without a backup")

        // The warning can be turned off for good, and back on.
        for shown in [false, true] {
            app.buttons["home.settings"].tap()
            reveal(button(startingWith: "Backup")).tap()
            let toggle = reveal(app.switches["Show backup warnings"].firstMatch)
            // A switch behind the see-through tab bar counts as reachable, but the tap goes to the bar.
            let bar = app.tabBars.firstMatch.frame.minY
            for _ in 0..<4 where toggle.frame.maxY > bar { app.swipeUp(velocity: .slow) }
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
            // Changing it must not leave the screen.
            XCTAssertFalse(app.navigationBars["Settings"].waitForExistence(timeout: 2), "Left the Backup screen")
            screenshot("Warnings \(shown ? "on" : "off")")
            XCTAssertTrue(app.navigationBars["Backup"].exists, app.debugDescription)
            back()
            XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 6), app.debugDescription)
            screenshot("Settings after warnings \(shown ? "on" : "off")")
            back()
            XCTAssertTrue(app.buttons["home.settings"].waitForExistence(timeout: 6))
            if shown { XCTAssertTrue(warning.waitForExistence(timeout: 6)) } else { waitUntilGone(warning) }
        }
        warning.tap()
        waitUntilGone(warning)

        app.buttons["home.settings"].tap()
        reveal(button(startingWith: "Backup")).tap()
        XCTAssertTrue(anything(containing: "Backed up today").waitForExistence(timeout: 6))
        screenshot("Backup")
        reveal(app.buttons["backup.savedList"]).tap()
        let saved = reveal(app.buttons["backup.saved"].firstMatch)
        XCTAssertTrue(saved.label.contains("Checked"), saved.label)
        saved.tap()
        XCTAssertTrue(app.staticTexts["This backup can be restored"].waitForExistence(timeout: 10))
        XCTAssertTrue(anything(containing: "Has every record on this phone").exists)
        screenshot("Backup check")
        app.buttons["Done"].tap()
        XCTAssertTrue(app.navigationBars["Saved backups"].waitForExistence(timeout: 6))
        back()
        XCTAssertTrue(app.navigationBars["Backup"].waitForExistence(timeout: 6))

        // The same file, chosen in the Files window.
        reveal(app.buttons["backup.checkFile"]).tap()
        // It opens on Next Set's own folder, with the backup one folder down.
        let list = app.cells.matching(NSPredicate(format: "label CONTAINS %@ OR identifier CONTAINS %@", "backups-", "backups-")).firstMatch
        let first = app.coordinate(withNormalizedOffset: CGVector(dx: 0.18, dy: 0.32))
        // On a slow Mac it shows Browse for a while first, where that place is On My iPhone.
        let browse = app.navigationBars["Browse"]
        if browse.waitForExistence(timeout: 2) { _ = list.waitForExistence(timeout: 40) }
        if list.waitForExistence(timeout: 8) { list.tap() } else { first.tap() }
        let file = app.cells.matching(NSPredicate(format: "label CONTAINS %@ OR identifier CONTAINS %@",
                                                  "Next Set auto", "Next Set auto")).firstMatch
        let found = file.waitForExistence(timeout: 8)
        screenshot("Files window")
        // The tap above opens the file itself when the window was only slow to show that it was in the folder already.
        let result = app.staticTexts["This backup can be restored"]
        if !result.waitForExistence(timeout: 2) {
            if found { file.tap() } else { first.tap() }
        }
        XCTAssertTrue(result.waitForExistence(timeout: 15))
        app.buttons["Done"].tap()

        // Choosing a folder reaches the app too. This one is refused because it's inside Next Set.
        let folder = app.buttons["backup.folder"]
        // A row half behind the see-through title bar counts as reachable, but the tap goes to the bar.
        let titleBar = app.navigationBars["Backup"].frame.maxY
        for _ in 0..<4 where !folder.isHittable || folder.frame.minY < titleBar { app.swipeDown() }
        folder.tap()
        let open = app.buttons["Open"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 15))
        screenshot("Folder window")
        open.tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(text(containing: "inside Next Set").exists)
        app.alerts.buttons["OK"].tap()
    }

    func testCustomExerciseAndTestedMaxes() {
        app.tabBars.buttons["1RM"].tap()
        let bench = app.buttons["1rm.tile.bench-press"]
        XCTAssertTrue(bench.waitForExistence(timeout: 6))
        XCTAssertTrue(bench.label.contains("110"), bench.label)
        bench.tap()
        XCTAssertTrue(bench.isSelected)
        bench.tap()
        XCTAssertFalse(bench.isSelected)

        for launch in 0..<2 {
            if launch == 1 { relaunch() }
            app.tabBars.buttons["Home"].tap()
            app.buttons["home.settings"].tap()
            app.buttons["Exercise library"].tap()
            let search = app.searchFields.firstMatch
            XCTAssertTrue(search.waitForExistence(timeout: 6))
            search.tap()
            search.typeText("Garage cable row")
            if launch == 0 { app.buttons["catalogue.addCustom"].tap() }
            XCTAssertTrue(button(startingWith: "Garage cable row").waitForExistence(timeout: 6))
            waitUntilGone(app.buttons["catalogue.addCustom"])
        }
    }

    /// With the setting on, 120 kg for 5 beats a 1RM of 110 kg. Deleting the set puts it back.
    func testAHeavierSetRaisesTheMax() {
        openSettings("Stats and records")
        let toggle = app.switches["stats.raisesMaxes"].firstMatch
        reveal(toggle)
        // As long as a finger's touch. Its shortest tap can be over before a busy simulator's switch sees it.
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).press(forDuration: 0.1)
        let on = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == '1'"), object: toggle)
        XCTAssertEqual(XCTWaiter.wait(for: [on], timeout: 6), .completed, "The setting didn’t turn on")
        screenshot("1RM updates")
        relaunch()
        reveal(app.buttons["programme.day.Push day"]).tap()
        retype(app.textFields["day.load.0"].firstMatch, "120")
        retype(app.textFields["day.reps.0"].firstMatch, "5")
        app.buttons["day.saveSet"].firstMatch.tap()
        XCTAssertTrue(app.buttons["day.saved.0"].firstMatch.waitForExistence(timeout: 6))
        XCTAssertTrue(anything(containing: "New 1RM").waitForExistence(timeout: 6))
        screenshot("New 1RM")
        // The keyboard is open on the next set, over the tab bar.
        back()
        app.tabBars.buttons["1RM"].tap()
        let bench = app.buttons["1rm.tile.bench-press"]
        XCTAssertTrue(bench.waitForExistence(timeout: 6))
        XCTAssertTrue(bench.label.contains("120"), bench.label)
        screenshot("1RM raised")

        app.tabBars.buttons["Home"].tap()
        reveal(app.buttons["programme.day.Push day"]).tap()
        XCTAssertTrue(anything(containing: "New 1RM").waitForExistence(timeout: 6))
        app.buttons["day.saved.0"].firstMatch.tap()
        XCTAssertTrue(app.buttons["day.deleteSet"].firstMatch.waitForExistence(timeout: 6))
        app.buttons["day.deleteSet"].firstMatch.tap()
        waitUntilGone(anything(containing: "New 1RM"))
        back()
        app.tabBars.buttons["1RM"].tap()
        XCTAssertTrue(bench.waitForExistence(timeout: 6))
        XCTAssertTrue(bench.label.contains("110"), bench.label)
    }

    /// Picks one on the grid, then makes it brighter with a slider.
    private func pickAnyColour(_ title: String) {
        reveal(app.buttons["colour.pick"].firstMatch).tap()
        let cell = app.buttons["colour.cell.4.8"].firstMatch
        XCTAssertTrue(cell.waitForExistence(timeout: 10), "The colour picker didn’t open")
        cell.tap()
        XCTAssertTrue(cell.isSelected)
        screenshot(title)
        app.buttons["Sliders"].firstMatch.tap()
        let slider = app.descendants(matching: .any)["colour.slider.Brightness"].firstMatch
        XCTAssertTrue(slider.waitForExistence(timeout: 6))
        XCTAssertEqual(slider.value as? String, "40%")
        let track = { slider.coordinate(withNormalizedOffset: CGVector(dx: $0, dy: 0.7)) }
        track(0.4).press(forDuration: 0.1, thenDragTo: track(0.7))
        XCTAssertNotEqual(slider.value as? String, "40%")
        // The picker once went back to its grid when a slider was let go. Another slide has to work without choosing Sliders again.
        let strength = app.descendants(matching: .any)["colour.slider.Strength"].firstMatch
        let before = strength.value as? String
        strength.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.7))
            .press(forDuration: 0.1, thenDragTo: strength.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7)))
        XCTAssertNotEqual(strength.value as? String, before)
        XCTAssertTrue(app.buttons["Sliders"].firstMatch.isSelected)
        screenshot(title + ", sliders")
        app.buttons["colour.close"].firstMatch.tap()
        waitUntilGone(app.buttons["colour.close"].firstMatch)
    }

    func testPickingACustomColour() {
        openSettings("Look and feel")
        reveal(button(startingWith: "Done, ")).tap()
        XCTAssertTrue(app.buttons["Mint"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["Mint"].isSelected)
        pickAnyColour("Colour picker")
        let custom = app.buttons["Custom colour"].firstMatch
        XCTAssertTrue(reveal(custom).isSelected)
        screenshot("Done, custom")
        // A built-in colour doesn't lose it.
        app.buttons["Slate"].tap()
        XCTAssertTrue(app.buttons["Slate"].isSelected)
        XCTAssertFalse(custom.isSelected)
        custom.tap()
        XCTAssertTrue(custom.isSelected)
        // The rest is in dark. The app is told, as the simulator ignores being switched from a test.
        app.launchArguments += ["-nextSetAppearance", "Dark"]
        relaunch()
        openSettings("Look and feel")
        XCTAssertTrue(reveal(button(startingWith: "Done, ")).label.contains("Custom"))
        screenshot("Look and feel, custom Done, dark")
        back()

        reveal(button(startingWith: "Stats and records")).tap()
        let squat = app.buttons["stats.liftColour.squat"].firstMatch
        reveal(squat).tap()
        XCTAssertTrue(app.buttons["Violet"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["Violet"].isSelected)
        pickAnyColour("Colour picker, lift, dark")
        back()
        XCTAssertTrue(reveal(squat).label.contains("custom"), squat.label)
        screenshot("Lift colours, dark")
        back()

        reveal(button(startingWith: "Program days")).tap()
        reveal(app.buttons["planner.edit.Leg day"].firstMatch).tap()
        reveal(button(startingWith: "Colour and icon")).tap()
        pickAnyColour("Colour picker, day, dark")
        XCTAssertTrue(app.buttons["Custom colour"].firstMatch.isSelected)
        screenshot("Edit day, custom colour, dark")
        app.buttons["Save"].firstMatch.tap()
        waitUntilGone(app.buttons["Custom colour"].firstMatch)
    }

    /// Pale colours in light. They are used exactly as picked, so the pictures should show that and a dark tick on them.
    func testAPaleCustomColourOnSetsAndButtons() {
        openSettings("Look and feel")
        for (row, cell) in [("Accent, ", "colour.cell.7.5"), ("Done, ", "colour.cell.7.11")] {
            reveal(button(startingWith: row)).tap()
            reveal(app.buttons["colour.pick"].firstMatch).tap()
            let pale = app.buttons[cell].firstMatch
            XCTAssertTrue(pale.waitForExistence(timeout: 10), "The colour picker didn’t open")
            pale.tap()
            app.buttons["colour.close"].firstMatch.tap()
            waitUntilGone(pale)
            XCTAssertTrue(reveal(app.buttons["Custom colour"].firstMatch).isSelected)
            screenshot(row + "pale")
            back()
            XCTAssertTrue(reveal(button(startingWith: row)).label.contains("Custom"))
        }
        back()
        back()
        reveal(app.buttons["programme.day.Push day"]).tap()
        let reps = app.textFields["day.reps.0"].firstMatch
        XCTAssertTrue(reps.waitForExistence(timeout: 6))
        reps.tap()
        reps.typeText("9")
        app.buttons["Done"].firstMatch.tap()
        app.buttons["day.save"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["Set 1 saved"].firstMatch.waitForExistence(timeout: 6))
        screenshot("Set saved, pale")
        back()
        XCTAssertTrue(app.buttons["home.settings"].waitForExistence(timeout: 6))
        screenshot("Home, pale")
    }

    func testDayTileSize() {
        let day = app.buttons["programme.day.Leg day"]
        var heights: [CGFloat] = []
        for size in ["Small", "Large"] {
            app.buttons["home.settings"].tap()
            app.buttons["Home layout"].tap()
            reveal(app.buttons["home.tileSize"].firstMatch).tap()
            app.buttons[size].firstMatch.tap()
            back()
            back()
            reveal(day)
            heights.append(day.frame.height)
            app.swipeDown()
        }
        XCTAssertGreaterThan(heights[1], heights[0])
    }

    func testSecretModeAfterSavingWeighIn() {
        app.buttons["home.settings"].tap()
        let toggle = app.switches["Secret mode"].firstMatch
        reveal(toggle)
        if toggle.value as? String != "1" {
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        }
        // Without it no alert is due, and the test would blame the weigh-in.
        let on = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == '1'"), object: toggle)
        XCTAssertEqual(XCTWaiter.wait(for: [on], timeout: 6), .completed, "Secret mode didn’t turn on")
        app.tabBars.buttons["Physique"].tap()
        reveal(app.buttons["Log weigh-in"]).tap()
        let input = app.textFields["Body weight in kilograms"]
        XCTAssertTrue(input.waitForExistence(timeout: 6))
        input.tap()
        input.typeText("80")
        app.buttons["weighIn.save"].tap()
        let roast = app.alerts.firstMatch
        XCTAssertTrue(roast.waitForExistence(timeout: 6))
        roast.buttons["OK"].tap()
        reveal(app.buttons["Log weigh-in"]).tap()
        app.buttons["Cancel"].tap()
        XCTAssertFalse(app.alerts.firstMatch.waitForExistence(timeout: 2))
    }

    func testOneTapRepsSaveAndTheLightMovesOn() {
        reveal(app.buttons["programme.day.Push day"]).tap()
        let reps = app.textFields["day.reps.0"].firstMatch
        XCTAssertTrue(reps.waitForExistence(timeout: 6))
        // The sample workouts have one set each, so only the first set opens with a weight.
        let second = app.textFields["day.load.1"].firstMatch
        second.tap()
        second.typeText("85")
        reps.tap()
        let target = app.buttons["day.quickTarget"]
        XCTAssertTrue(target.waitForExistence(timeout: 6))
        XCTAssertTrue(target.isHittable)
        screenshot("Logging with the keypad")
        target.tap()
        XCTAssertTrue(app.buttons["Set 1 saved"].firstMatch.waitForExistence(timeout: 6))
        // The keypad stays up for the next set.
        XCTAssertTrue(target.waitForExistence(timeout: 6))
        target.tap()
        XCTAssertTrue(app.buttons["day.savedTogether"].firstMatch.waitForExistence(timeout: 6)
                      || app.buttons["Set 2 saved"].firstMatch.exists)
        // The third set has no weight yet, so the keypad asks for that first.
        XCTAssertTrue(app.buttons["Next, reps"].waitForExistence(timeout: 6))
    }

    func testSkippingADayCanBeUndone() {
        XCTAssertTrue(app.buttons["Start Leg day"].waitForExistence(timeout: 6))
        let strip = app.descendants(matching: .any)["home.dayStrip"].firstMatch
        XCTAssertEqual(strip.label, "Leg day, 1 of 3")
        app.buttons["Skip"].tap()
        XCTAssertTrue(app.buttons["Start Pull day"].waitForExistence(timeout: 6))
        XCTAssertEqual(strip.label, "Pull day, 2 of 3")
        screenshot("Skipped")
        app.buttons["home.undoSkip"].tap()
        XCTAssertTrue(app.buttons["Start Leg day"].waitForExistence(timeout: 6))
        XCTAssertEqual(strip.label, "Leg day, 1 of 3")
    }

    func testChoosingADayForEachWeekday() {
        openSettings("Program days")
        XCTAssertTrue(reveal(app.buttons["planner.week"].firstMatch).label.contains("Off"))
        app.buttons["planner.week"].firstMatch.tap()
        let on = app.switches["week.on"].firstMatch
        XCTAssertTrue(on.waitForExistence(timeout: 6))
        on.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        let today = Calendar.current.component(.weekday, from: .now)
        // In order, Leg day would be first.
        for (weekday, day) in [(today, "Push day"), (today % 7 + 1, "Leg day"), ((today + 1) % 7 + 1, "Push day")] {
            reveal(app.buttons["week.day.\(weekday)"].firstMatch).tap()
            let choice = app.buttons[day].firstMatch
            XCTAssertTrue(choice.waitForExistence(timeout: 6))
            choice.tap()
            XCTAssertTrue(app.buttons.matching(identifier: "week.day.\(weekday)")
                .matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", day, day)).firstMatch.waitForExistence(timeout: 6))
        }
        screenshot("Weekly schedule")

        relaunch()
        XCTAssertTrue(app.buttons["Start Push day"].waitForExistence(timeout: 6))
        XCTAssertTrue(anything(containing: "Today").exists)
        screenshot("Home by weekday")
        app.buttons["Skip"].tap()
        XCTAssertTrue(app.buttons["Start Leg day"].waitForExistence(timeout: 6))
        XCTAssertTrue(anything(containing: "Tomorrow").exists)
        app.buttons["Skip"].tap()
        XCTAssertTrue(app.buttons["Start Push day"].waitForExistence(timeout: 6))
        // After the last one it comes back to today.
        app.buttons["Skip"].tap()
        XCTAssertTrue(anything(containing: "Today").waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["Start Push day"].exists)
    }

    func testChangingTheAppIcon() {
        openSettings("Look and feel")
        let tally = reveal(app.buttons["Tally app icon"])
        screenshot("App icons")
        XCTAssertFalse(tally.isSelected)
        tally.tap()
        // iOS says the icon changed. Which app shows the message depends on the iOS version.
        let phone = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for _ in 0..<10 where !tally.isSelected {
            if let ok = [app.alerts.buttons["OK"], phone.alerts.buttons["OK"]].first(where: \.exists) { ok.tap() }
            Thread.sleep(forTimeInterval: 0.5)
        }
        XCTAssertTrue(tally.isSelected)
        XCTAssertFalse(app.buttons["Blue ring app icon"].isSelected)
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 1.5)
        let home = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        home.name = "Icon on the Home Screen"
        home.lifetime = .keepAlways
        add(home)
    }

    func testCorrectingAPastWorkoutFromTheCalendar() {
        app.tabBars.buttons["Stats"].tap()
        reveal(button(startingWith: "Workout calendar")).tap()
        // The newest sample workout was yesterday, which can be in the month before.
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: .now)!
        if !Calendar.current.isDate(yesterday, equalTo: .now, toGranularity: .month) { app.buttons["Previous month"].tap() }
        let day = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ AND label ENDSWITH %@",
                                                   "\(Calendar.current.component(.day, from: yesterday)) ", "trained")).firstMatch
        XCTAssertTrue(day.waitForExistence(timeout: 6))
        day.tap()
        let workout = app.buttons["calendar.workout"].firstMatch
        XCTAssertTrue(workout.waitForExistence(timeout: 6))
        XCTAssertTrue(workout.label.contains("85 kg × 5"), workout.label)
        workout.tap()
        retype(app.textFields["workout.reps"].firstMatch, "6")
        screenshot("Edit workout")
        app.buttons["Save"].tap()
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", "85 kg × 6"), object: workout)
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 6), .completed)
    }
}
