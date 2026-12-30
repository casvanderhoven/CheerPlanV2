import XCTest

/// Walks through the app as a new user, and keeps a picture of each screen.
final class FlowTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-reset", "-AppleLanguages", "(en)", "-AppleLocale", "en_NL"]
        addUIInterruptionMonitor(withDescription: "Permission") { alert in
            for title in ["Allow While Using App", "Allow Once", "Allow"] where alert.buttons[title].exists {
                alert.buttons[title].tap()
                return true
            }
            return false
        }
        app.launch()
    }

    /// An active lock screen activity can start the app again without the test arguments. Remove it after each test.
    override func tearDown() {
        app.terminate()
        app.launchArguments = ["-reset"]
        app.launch()
        _ = app.buttons["Add a race"].waitForExistence(timeout: 15)
        app.terminate()
    }

    private func shot(_ name: String) {
        // The map needs a moment to load its tiles.
        Thread.sleep(forTimeInterval: 3)
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    private func tap(_ e: XCUIElement, _ wait: TimeInterval = 15) {
        XCTAssertTrue(e.waitForExistence(timeout: wait), "Missing: \(e)")
        e.tap()
    }

    func testPlanAndPracticeRaceDay() throws {
        shot("01-start")
        tap(app.buttons["See an example"])
        XCTAssertTrue(app.buttons["spot-1"].waitForExistence(timeout: 30))
        shot("02-plan")
        tap(app.buttons["open-map"])
        shot("03-map")
        // One trip at a time, and a new spot with its effect on the plan.
        tap(app.buttons["Next trip"])
        tap(app.buttons["Next trip"])
        shot("03b-one-trip")
        tap(app.buttons["Previous trip"])
        tap(app.buttons["Previous trip"])
        tap(app.buttons["Done"])
        app.swipeUp()
        shot("04-plan-list")
        // After the scroll, the first row can be under the title bar. Tap a row in the middle of the screen.
        let rows = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Directions'")).allElementsBoundByIndex
        let height = app.frame.height
        let row = rows.first { $0.frame.minY > height * 0.2 && $0.frame.maxY < height * 0.8 }
        tap(try XCTUnwrap(row))
        shot("05-directions")
        tap(app.buttons["Done"])
        tap(app.buttons["spot-3"])
        shot("06-spot")
        tap(app.buttons["Done"])
        app.swipeUp()
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Closed roads'")).firstMatch)
        shot("07-closed-roads")
        tap(app.buttons["Done"])
        tap(app.buttons["Share"])
        shot("08-share")
        tap(app.buttons["Done"])
        // The example race is in two weeks, so practice is the main button.
        XCTAssertFalse(app.buttons["Start race day"].exists)
        tap(app.buttons["Practice race day"])
        XCTAssertTrue(app.buttons["Start directions"].waitForExistence(timeout: 20))
        shot("09-leave")
        app.buttons["Start directions"].tap()
        shot("10-navigation")
        app.buttons["Skip ahead"].tap()
        shot("11-navigation-turn")
        tap(app.buttons["Road is closed"])
        XCTAssertTrue(app.buttons["Road is open"].waitForExistence(timeout: 10))
        shot("12-road-closed")
        tap(app.buttons["instruction"])
        shot("13-all-directions")
        tap(app.buttons["Done"])
        tap(app.buttons["I am at the spot"])
        shot("14-wait")
        app.buttons["Skip ahead"].tap()
        app.buttons["Skip ahead"].tap()
        shot("15-overdue")
        tap(app.buttons["Add a time"].firstMatch)
        shot("14b-add-time")
        tap(app.buttons["Cancel"])
        tap(app.buttons["I saw Noor"])
        tap(app.buttons["I am at the spot"])
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'I missed Noor'")).firstMatch)
        shot("16-missed")
        for _ in 0..<8 {
            if app.buttons["Start directions"].exists { app.buttons["Start directions"].tap() }
            guard app.buttons["I am at the spot"].waitForExistence(timeout: 5) else { break }
            app.buttons["I am at the spot"].tap()
            tap(app.buttons["I saw Noor"])
        }
        XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 10))
        shot("17-results")
        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["Practice race day"].waitForExistence(timeout: 10))
    }

    func testNextSpotAfterALongWait() {
        tap(app.buttons["See an example"])
        tap(app.buttons["Practice race day"], 30)
        tap(app.buttons["Start directions"], 20)
        tap(app.buttons["I am at the spot"])
        let late = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'You are now too late for the next spot'")).firstMatch
        for _ in 0..<12 where !late.exists {
            app.buttons["Skip ahead"].tap()
            _ = late.waitForExistence(timeout: 2)
        }
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'I missed Noor'")).firstMatch)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Try the'")).firstMatch.waitForExistence(timeout: 10))
        shot("18-next-spot")
        tap(app.buttons["Start directions"])
        XCTAssertTrue(app.buttons["I am at the spot"].waitForExistence(timeout: 10))
    }

    func testTimesOnTheWay() {
        tap(app.buttons["See an example"])
        XCTAssertTrue(app.buttons["spot-1"].waitForExistence(timeout: 30))
        app.swipeUp()
        app.swipeUp()
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Runners, start time'")).firstMatch)
        tap(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Times on the way'")).firstMatch)
        shot("22-times-on-the-way")
    }

    func testNewRaceAndSettings() {
        // The list on the web can get a course for Berlin at any time. The test list has none.
        app.terminate()
        app.launchArguments.append("-test-list")
        app.launch()
        tap(app.buttons["Add a race"])
        shot("20-new-race")
        let berlin = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Berlin'")).firstMatch
        for _ in 0..<6 where !(berlin.exists && berlin.isHittable) { app.swipeUp() }
        tap(berlin)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'the course for the Berlin Marathon'")).firstMatch.waitForExistence(timeout: 10))
        shot("20c-no-course-yet")
        XCTAssertFalse(app.buttons["Continue"].exists)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        tap(app.buttons["My race isn't listed"])
        shot("20d-not-listed")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        tap(app.buttons["Cancel"])
        tap(app.buttons["A friend sent me a race"])
        shot("20b-friend")
        tap(app.buttons["Cancel"])
        tap(app.buttons["Settings"])
        shot("21-settings")
        tap(app.buttons["Done"])
    }

    /// All questions of the first use, with a course from a file.
    private func answerQuestions(_ clock: String) {
        app.terminate()
        app.launchArguments = ["-reset", "-test-course", "-AppleLanguages", "(en)", "-AppleLocale", clock]
        app.launch()
        tap(app.buttons["Add a race"])
        shot("60-race-\(clock)")
        tap(app.buttons["Continue"])
        // During the change of screens, the buttons of both screens exist.
        XCTAssertTrue(app.textFields["runner"].waitForExistence(timeout: 10))
        let one = XCTNSPredicateExpectation(predicate: NSPredicate(format: "count == 1"), object: app.buttons.matching(identifier: "Continue"))
        XCTAssertEqual(XCTWaiter().wait(for: [one], timeout: 10), .completed)
        XCTAssertFalse(app.buttons["Continue"].isEnabled)
        tap(app.textFields["runner"])
        app.textFields["runner"].typeText("Noor\n")
        shot("61-runner-\(clock)")
        tap(app.buttons["Continue"])
        XCTAssertTrue(app.buttons["I don't know yet"].waitForExistence(timeout: 10))
        shot("62-place-\(clock)")
        tap(app.buttons["I don't know yet"])
        tap(app.buttons["mode-cycle"])
        shot("63-travel-\(clock)")
        tap(app.buttons["Make my plan"])
        XCTAssertTrue(app.buttons["spot-1"].waitForExistence(timeout: 60))
        shot("64-plan-\(clock)")
    }

    func testFirstUse() { answerQuestions("en_NL") }

    /// Miles and a clock with AM and PM.
    func testFirstUseInTheUnitedStates() {
        answerQuestions("en_US")
        app.swipeUp()
        shot("65-plan-list-en_US")
    }

    /// A race from the list has its course, streets and closures, so the plan is ready without the street service.
    func testRaceFromTheList() {
        app.terminate()
        app.launchArguments = ["-reset", "-test-list", "-AppleLanguages", "(en)", "-AppleLocale", "en_NL"]
        app.launch()
        tap(app.buttons["Add a race"])
        tap(app.searchFields.firstMatch)
        app.searchFields.firstMatch.typeText("liege")
        let race = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Liège'")).firstMatch
        XCTAssertTrue(race.waitForExistence(timeout: 10))
        shot("80-search")
        tap(race)
        tap(app.textFields["runner"])
        app.textFields["runner"].typeText("Noor\n")
        tap(app.buttons["Continue"])
        tap(app.buttons["I don't know yet"])
        tap(app.buttons["mode-cycle"])
        tap(app.buttons["Make my plan"])
        XCTAssertTrue(app.buttons["spot-1"].waitForExistence(timeout: 30))
        shot("81-plan")
        app.swipeUp()
        app.swipeUp()
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Closed roads'")).firstMatch)
        // A swipe on the map moves the map, not the screen.
        app.buttons["Find a street by name"].swipeUp()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Looked up for this race'")).firstMatch.waitForExistence(timeout: 10))
        shot("82-closures")
    }

    func testReminder() {
        tap(app.buttons["See an example"])
        tap(app.buttons["Remind me when to leave"], 30)
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow"]
        if allow.waitForExistence(timeout: 10) { allow.tap() }
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'We'")).firstMatch.waitForExistence(timeout: 10))
        shot("70-reminder")
        // Another choice of travel gives another plan.
        app.swipeUp()
        app.swipeUp()
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Runners, start time'")).firstMatch)
        app.swipeUp()
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Getting around'")).firstMatch)
        tap(app.buttons["mode-transit"])
        shot("71-getting-around")
        tap(app.buttons["Make a new plan"])
        XCTAssertTrue(app.buttons["Undo"].waitForExistence(timeout: 30))
        shot("72-new-plan")
        // A trip by metro gets its time from Apple Maps.
        tap(app.buttons["spot-2"])
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Travel'")).firstMatch)
        tap(app.buttons["Metro or train"])
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Travel time from Apple Maps'")).firstMatch.waitForExistence(timeout: 30))
        shot("73-metro-time")
    }

    func testUndoAfterDelete() {
        tap(app.buttons["See an example"])
        XCTAssertTrue(app.buttons["spot-1"].waitForExistence(timeout: 30))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let row = app.cells.firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.swipeLeft()
        tap(app.buttons["Delete"])
        shot("40-deleted")
        tap(app.buttons["Undo"])
        XCTAssertTrue(app.cells.firstMatch.waitForExistence(timeout: 10))
    }

    func testDutch() {
        app.terminate()
        app.launchArguments = ["-reset", "-AppleLanguages", "(nl)", "-AppleLocale", "nl_NL"]
        app.launch()
        shot("50-start-nl")
        tap(app.buttons["Bekijk een voorbeeld"])
        XCTAssertTrue(app.buttons["spot-1"].waitForExistence(timeout: 30))
        shot("51-plan-nl")
        tap(app.buttons["open-map"])
        shot("52-map-nl")
        tap(app.buttons["Klaar"])
        tap(app.buttons["Oefen de wedstrijddag"])
        tap(app.buttons["Start de route"], 20)
        app.buttons["Vooruit"].tap()
        shot("53-directions-nl")
        app.buttons["Sluit"].tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        tap(app.buttons["Nieuwe wedstrijd"])
        shot("54-new-race-nl")
    }

    func testRealRaceDayKeepsItsProgress() {
        app.terminate()
        app.launchArguments.append("-race-today")
        app.launch()
        tap(app.buttons["See an example"])
        tap(app.buttons["Start race day"], 30)
        app.tap()
        tap(app.buttons["Start directions"], 30)
        XCTAssertTrue(app.buttons["I am at the spot"].waitForExistence(timeout: 20))
        shot("30-real-race-day")
        app.terminate()
        app.launchArguments.removeAll { $0 == "-reset" }
        app.launch()
        tap(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Race day is in progress'")).firstMatch)
        tap(app.buttons["Continue race day"])
        XCTAssertTrue(app.buttons["I am at the spot"].waitForExistence(timeout: 20))
    }
}
