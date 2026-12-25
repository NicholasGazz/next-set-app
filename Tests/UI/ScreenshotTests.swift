import XCTest

/// Photographs the main screens with made-up data, to compare with the design. Each look is its own test.
final class ScreenshotTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("These tests use an isolated iPhone simulator store.")
        #else
        // One missing screen shouldn't cost the rest of the pictures.
        continueAfterFailure = true
        #endif
    }

    override func tearDown() {
        XCUIDevice.shared.appearance = .light
        super.tearDown()
    }

    func testLight() { photograph(.light) }
    func testDark() { photograph(.dark) }
    func testLargeText() { photograph(.light, size: "UICTContentSizeCategoryAccessibilityM") }
    func testLargestText() { photograph(.light, size: "UICTContentSizeCategoryAccessibilityXXXL", all: false) }

    /// Temporary: the same page with each way of keeping its small title readable.
    func testTitleTrial() {
        var results: [String] = []
        for way in ["now", "late", "own", "scheme", "style", "words"] {
            app = XCUIApplication()
            app.launchEnvironment["TRAINING_LOG_UI_TEST_ID"] = UUID().uuidString
            app.launchEnvironment["TRAINING_LOG_SCREENSHOT_DATA"] = "1"
            app.launchEnvironment["TRAINING_LOG_TITLE_TRIAL"] = way
            app.launchArguments += ["-nextSetAppearance", "Light"]
            app.launch()
            XCTAssertTrue(app.buttons["home.settings"].waitForExistence(timeout: 30))
            tab("Physique")
            take("\(way) 1 top")
            let top = titleContrast(app.screenshot()) ?? 0
            app.swipeUp()
            take("\(way) 2 lower")
            let lower = titleContrast(app.screenshot()) ?? 0
            app.swipeDown()
            app.swipeDown()
            take("\(way) 3 top again")
            let again = titleContrast(app.screenshot()) ?? 0
            results.append("TRIAL passed or failed: \(way) top \(top) lower \(lower) again \(again)")
            app.terminate()
        }
        XCTFail(results.joined(separator: " | "))
    }

    /// Whether the picture, or only the bar at its top, is mostly dark.
    private func isDark(_ picture: XCUIScreenshot, topOnly: Bool = false) -> Bool {
        brightness(picture, topOnly: topOnly).map { $0 < 128 } ?? false
    }

    /// From 0, black, to 255, white: the average of a tiny grey copy.
    private func brightness(_ picture: XCUIScreenshot, topOnly: Bool = false) -> Int? {
        let side = 16
        guard let whole = picture.image.cgImage,
              let image = topOnly ? whole.cropping(to: CGRect(x: 0, y: 0, width: whole.width, height: whole.height / 9)) : whole,
              let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        guard let data = context.data else { return nil }
        let dots = UnsafeRawBufferPointer(start: data, count: side * side)
        return dots.reduce(0) { $0 + Int($1) } / dots.count
    }

    /// How far the small title in the bar stands out from what is behind it, as a contrast ratio.
    private func titleContrast(_ picture: XCUIScreenshot) -> Double? {
        guard let whole = picture.image.cgImage else { return nil }
        let wide = Double(whole.width), high = Double(whole.height)
        let place = CGRect(x: wide * 0.36, y: high * 0.066, width: wide * 0.28, height: high * 0.032).integral
        guard let image = whole.cropping(to: place),
              let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                      bytesPerRow: image.width, space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let data = context.data else { return nil }
        let dots = UnsafeRawBufferPointer(start: data, count: image.width * image.height).sorted()
        // Most of the area is the bar, so its middle value is the background. The letters are at one end or the other.
        func light(_ part: Double) -> Double {
            let value = Double(dots[Int(Double(dots.count) * part)]) / 255
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        let bar = light(0.5) + 0.05
        return max(bar / (light(0.004) + 0.05), (light(0.996) + 0.05) / bar)
    }

    private func photograph(_ appearance: XCUIDevice.Appearance, size: String? = nil, all: Bool = true) {
        XCUIDevice.shared.appearance = appearance
        app = XCUIApplication()
        app.launchEnvironment["TRAINING_LOG_UI_TEST_ID"] = UUID().uuidString
        app.launchEnvironment["TRAINING_LOG_SCREENSHOT_DATA"] = "1"
        // The simulator can ignore the line above, so the app is told as well.
        app.launchArguments += ["-nextSetAppearance", appearance == .dark ? "Dark" : "Light"]
        if let size { app.launchArguments += ["-UIPreferredContentSizeCategoryName", size] }
        app.launch()
        XCTAssertTrue(app.buttons["home.settings"].waitForExistence(timeout: 30))
        XCTAssertEqual(isDark(app.screenshot()), appearance == .dark, "The pictures are in the wrong appearance")
        take("Home")
        app.swipeUp()
        take("Home, lower")
        for _ in 0..<4 where !app.buttons["home.start"].isHittable { app.swipeDown() }

        open("home.start")
        let reps = app.textFields["day.reps.0"].firstMatch
        if reach(reps) {
            take("Logging")
            reps.tap()
            let target = app.buttons["day.quickTarget"]
            if reach(target, scrolling: false) {
                take("Logging, keypad")
                target.tap()
                _ = app.buttons["Set 1 saved"].firstMatch.waitForExistence(timeout: 6)
                take("Logging, one saved")
            }
            let done = app.buttons["Done"].firstMatch
            if done.exists {
                done.tap()
                let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: done)
                XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 6), .completed, "The keypad stayed up after Done")
            }
            take("Logging, keypad down")
        }
        back()
        if open("programme.day.Pull") {
            _ = app.textFields["day.reps.0"].firstMatch.waitForExistence(timeout: 6)
            app.swipeUp()
            take("Logging, assisted")
            XCTAssertEqual(isDark(app.screenshot(), topOnly: true), appearance == .dark, "The bar over the sets is in the wrong colour")
            back()
        }

        tab("Stats")
        _ = app.buttons["stats.chooseExercise"].waitForExistence(timeout: 6)
        take("Stats")
        app.swipeUp()
        take("Stats, lower")
        tab("Physique")
        take("Physique")
        let bar = brightness(app.screenshot(), topOnly: true)
        XCTAssertLessThan(titleContrast(app.screenshot()) ?? 9, 1.5, "The small title shows as well as the large one")
        app.swipeUp()
        take("Physique, lower")
        // iOS 18 blurs the photos behind the title instead.
        if #available(iOS 26, *), let bar, let scrolled = brightness(app.screenshot(), topOnly: true) {
            XCTAssertLessThan(abs(bar - scrolled), 20, "Photos show behind the title")
        }
        XCTAssertGreaterThan(titleContrast(app.screenshot()) ?? 0, 4.5, "The title can't be read over the photos")
        tab("1RM")
        take("1RM")
        app.swipeUp()
        take("1RM, lower")
        guard all else { return }

        if open("1rm.log") {
            take("Log 1RM")
            app.buttons["Cancel"].firstMatch.tap()
        }
        tab("Physique")
        for _ in 0..<4 where !app.buttons["Log weigh-in"].firstMatch.isHittable { app.swipeDown() }
        app.buttons["Log weigh-in"].firstMatch.tap()
        take("Log weigh-in")
        app.buttons["Cancel"].firstMatch.tap()
        if open("physique.compare") {
            take("Compare photos")
            back()
        }
        tab("Stats")
        if tap(startingWith: "Workout calendar") {
            let day = app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", "trained")).firstMatch
            if day.waitForExistence(timeout: 6) { day.tap() }
            take("Calendar")
            let workout = app.buttons["calendar.workout"].firstMatch
            if reach(workout) {
                workout.tap()
                take("Edit workout")
                app.buttons["Cancel"].firstMatch.tap()
            }
            back()
        }
        tab("Home")
        if open("home.progress") {
            _ = app.staticTexts["progress.period"].waitForExistence(timeout: 6)
            take("Progress, week")
            app.swipeUp()
            take("Progress, lower")
            back()
        }
        for _ in 0..<6 where !app.buttons["home.settings"].isHittable { app.swipeDown() }
        app.buttons["home.settings"].tap()
        take("Settings")
        for name in ["Program days", "Exercise library", "Training reminder", "Look and feel", "Home layout", "Logging",
                     "Stats and records", "Backup"] {
            guard tap(startingWith: name) else { continue }
            take(name)
            if name == "Program days", open("planner.edit.Legs") {
                take("Edit day")
                app.buttons["Cancel"].firstMatch.tap()
            }
            back()
        }
    }

    // MARK: Helpers

    private func take(_ title: String) {
        // Let the last movement finish.
        Thread.sleep(forTimeInterval: 0.8)
        let picture = XCTAttachment(screenshot: app.screenshot())
        picture.name = title
        picture.lifetime = .keepAlways
        add(picture)
    }

    private func tab(_ name: String) { app.tabBars.buttons[name].tap() }

    private func back() { app.navigationBars.buttons.element(boundBy: 0).tap() }

    private func reach(_ element: XCUIElement, scrolling: Bool = true) -> Bool {
        _ = element.waitForExistence(timeout: 5)
        if scrolling { for _ in 0..<8 where !(element.exists && element.isHittable) { app.swipeUp(velocity: .slow) } }
        let found = element.exists && element.isHittable
        XCTAssertTrue(found, "Couldn’t reach \(element)")
        return found
    }

    @discardableResult
    private func open(_ identifier: String) -> Bool {
        let button = app.buttons[identifier].firstMatch
        guard reach(button) else { return false }
        button.tap()
        return true
    }

    private func tap(startingWith text: String) -> Bool {
        let button = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", text)).firstMatch
        guard reach(button) else { return false }
        button.tap()
        return true
    }
}
