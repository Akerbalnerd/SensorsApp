import XCTest

/// Walks through the pages the way a person would and keeps a screenshot of each.
@MainActor
final class ScreenshotTests: XCTestCase {
    private var screenshotCount = 0
    private var screenshotPrefix = "screen"

    func testPagesAndCustomPage() {
        let app = XCUIApplication()
        // Start from a known custom page whatever an earlier run saved.
        app.launchArguments = ["-customPage", "(speed, trueHeading, altitude, userAcceleration)"]
        app.launch()

        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow While Using App"]
        if allow.waitForExistence(timeout: 5) { allow.tap() }

        // The workflow simulates movement, so a speed should appear.
        let speed = app.staticTexts.matching(NSPredicate(format: "label MATCHES '[0-9.]+ km/h'")).firstMatch
        XCTAssertTrue(speed.waitForExistence(timeout: 20), "No GPS speed")
        keepScreenshot(of: app)

        // Drag a measurement from the tray onto the first tile.
        app.buttons["Edit"].tap()
        let tray = element("tray-latitude", in: app)
        XCTAssertTrue(tray.waitForExistence(timeout: 5))
        keepScreenshot(of: app)
        drag(tray, to: element("tile-speed", in: app))
        let latitude = element("tile-latitude", in: app)
        XCTAssertTrue(latitude.waitForExistence(timeout: 5), "The dropped measurement is not on the page")

        // Drag it to another place on the page.
        let before = latitude.frame
        drag(latitude, to: element("tile-trueHeading", in: app))
        Thread.sleep(forTimeInterval: 1)
        XCTAssertNotEqual(latitude.frame, before, "The tile did not move")

        element("tray-longitude", in: app).tap()
        XCTAssertTrue(element("tile-longitude", in: app).waitForExistence(timeout: 5))
        app.buttons["Done"].tap()
        keepScreenshot(of: app)

        for (tab, screens) in [("Location", 2), ("Motion", 2), ("Phone", 2)] {
            app.tabBars.buttons[tab].tap()
            for screen in 1...screens {
                keepScreenshot(of: app)
                if screen < screens { scroll(app) }
            }
        }
        XCTAssertTrue(app.switches.element(boundBy: 0).exists, "Did not reach the end of the Phone page")
    }

    func testDisplayModes() {
        let app = XCUIApplication()
        app.launchArguments = ["-customPage", "(speed, trueHeading, pressure, userAcceleration, activity, steps)"]
        app.launch()
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow While Using App"]
        if allow.waitForExistence(timeout: 5) { allow.tap() }
        Thread.sleep(forTimeInterval: 10) // Fill the acceleration plot.

        chooseMode("lcars", in: app)
        XCTAssertTrue(app.staticTexts["MY PAGE"].waitForExistence(timeout: 5), "LCARS did not turn on")
        keepScreenshotsOfPages(of: app, as: "screen-lcars")

        app.tabBars.buttons["My page"].tap()
        chooseMode("tricorder", in: app)
        let plotKey = app.buttons["Show acceleration plot"]
        XCTAssertTrue(plotKey.waitForExistence(timeout: 5), "The tricorder did not turn on")
        keepScreenshotsOfPages(of: app, as: "screen-tricorder")
        app.buttons["Show Steps and activity"].tap()
        XCTAssertTrue(app.staticTexts["STEPS AND ACTIVITY"].waitForExistence(timeout: 5))
        keepScreenshot(of: app)
        plotKey.tap()
        keepScreenshot(of: app)

        // The tiles sit inside the tricorder's screen, so check that dropping still works there.
        app.tabBars.buttons["My page"].tap()
        app.buttons["Edit"].tap()
        let tray = element("tray-latitude", in: app)
        XCTAssertTrue(tray.waitForExistence(timeout: 5))
        drag(tray, to: element("tile-speed", in: app))
        XCTAssertTrue(element("tile-latitude", in: app).waitForExistence(timeout: 5), "The drop did not work")
        keepScreenshot(of: app)
        app.buttons["Done"].firstMatch.tap()

        chooseMode("trail", in: app)
        XCTAssertTrue(plotKey.waitForNonExistence(timeout: 5), "The tricorder did not turn off")
        keepScreenshotsOfPages(of: app, as: "screen-trail")

        // Chosen from a page that this mode doesn't have.
        chooseMode("terminal", in: app)
        screenshotPrefix = "screen-terminal"
        screenshotCount = 0
        let line = element("line-speed", in: app)
        XCTAssertTrue(line.waitForExistence(timeout: 5), "The terminal did not turn on")
        XCTAssertTrue(element("line-soundLevel", in: app).isHittable, "Not everything fits on the page")
        XCTAssertFalse(app.tabBars.buttons["Location"].exists)
        keepScreenshot(of: app)
        app.buttons["Options"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["Proximity sensor"].firstMatch.waitForExistence(timeout: 5), "No options")
        keepScreenshot(of: app)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.7)).tap()
        Thread.sleep(forTimeInterval: 1)
        app.tabBars.buttons["Tools"].tap()
        openTool("scan", in: app)
        goBack(app)
        openTool("metalDetector", in: app)
        keepScreenshot(of: app)
        app.tabBars.buttons["Terminal"].tap()

        chooseMode("standard", in: app)
        XCTAssertTrue(app.tabBars.buttons["Location"].waitForExistence(timeout: 5), "The other pages did not return")
    }

    private func keepScreenshotsOfPages(of app: XCUIApplication, as prefix: String) {
        screenshotPrefix = prefix
        screenshotCount = 0
        for tab in ["My page", "Location", "Motion", "Phone"] {
            app.tabBars.buttons[tab].tap()
            keepScreenshot(of: app)
        }
    }

    private func chooseMode(_ mode: String, in app: XCUIApplication) {
        app.buttons["Settings"].firstMatch.tap()
        let row = element("mode-\(mode)", in: app)
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: 5))
    }

    /// Opens every tool. The simulator has none of their hardware, so they show made-up values.
    func testTools() {
        screenshotPrefix = "screen-tools"
        let app = XCUIApplication()
        app.launchArguments = ["-recordedReadings", "(speed, userAcceleration, pressure)"]
        app.launch()
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow While Using App"]
        if allow.waitForExistence(timeout: 5) { allow.tap() }

        app.tabBars.buttons["Tools"].tap()
        keepScreenshot(of: app)

        // Record in the background of the other tools, then look at the graphs.
        openTool("recording", in: app)
        app.buttons["Record"].tap()
        XCTAssertTrue(app.buttons["Stop"].waitForExistence(timeout: 5), "Recording did not start")
        Thread.sleep(forTimeInterval: 2)
        keepScreenshot(of: app)
        goBack(app)

        for (tool, value) in [
            ("drive", "s"), ("flight", "km/h"), ("metalDetector", "µT"), ("spectrum", "Hz"), ("light", "lux"), ("pulse", "bpm"),
            ("distanceFinder", "3.27 m"), ("infrared", "simulator"), ("radiation", "Counting"),
        ] {
            openTool(tool, in: app)
            let reading = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", value)).firstMatch
            XCTAssertTrue(reading.waitForExistence(timeout: 10), "No value in \(tool)")
            Thread.sleep(forTimeInterval: 3)
            keepScreenshot(of: app)
            goBack(app)
        }

        openTool("liveActivity", in: app)
        element("live-slot-1", in: app).tap()
        app.buttons["Flight distance left"].firstMatch.tap()
        let preview = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Distance left'")).firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: 5), "The reading was not chosen")
        keepScreenshot(of: app)
        goBack(app)

        openTool("bluetooth", in: app)
        XCTAssertTrue(element("Headphones", in: app).exists
            || app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Headphones'")).firstMatch
                .waitForExistence(timeout: 5))
        keepScreenshot(of: app)
        goBack(app)

        openTool("rangefinder", in: app)
        for (method, setting) in [
            ("LiDAR", "The most accurate"), ("Two lenses", "Distance between lenses"),
            ("Size", "Height of the target"), ("Tilt", "Height of the iPhone"),
        ] {
            app.buttons[method].firstMatch.tap()
            let distance = app.staticTexts.matching(NSPredicate(format: "label MATCHES '.*[0-9] c?m.*Likely.*'")).firstMatch
            XCTAssertTrue(distance.waitForExistence(timeout: 5), "No distance with \(method)")
            let text = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", setting)).firstMatch
            XCTAssertTrue(text.waitForExistence(timeout: 5), "\(method) was not chosen")
            keepScreenshot(of: app)
        }
        goBack(app)

        openTool("recording", in: app)
        app.buttons["Stop"].tap()
        let saved = element("saved-recording", in: app)
        XCTAssertTrue(saved.waitForExistence(timeout: 5), "The recording was not saved")
        keepScreenshot(of: app)
        saved.tap()
        XCTAssertTrue(app.staticTexts["GPS speed (km/h)"].waitForExistence(timeout: 10), "No graph")
        keepScreenshot(of: app)
        goBack(app)
        goBack(app)

        // The tools take on the display mode too.
        app.tabBars.buttons["My page"].tap()
        chooseMode("trail", in: app)
        app.tabBars.buttons["Tools"].tap()
        openTool("drive", in: app)
        keepScreenshot(of: app)
        app.tabBars.buttons["My page"].tap()
        chooseMode("tricorder", in: app)
        app.tabBars.buttons["Tools"].tap()
        goBack(app)
        openTool("metalDetector", in: app)
        keepScreenshot(of: app)
        app.tabBars.buttons["My page"].tap()
        chooseMode("standard", in: app)
    }

    private func openTool(_ tool: String, in app: XCUIApplication) {
        let row = element("tool-\(tool)", in: app)
        XCTAssertTrue(row.waitForExistence(timeout: 5), "\(tool) is missing")
        if !row.isHittable { scroll(app) }
        row.tap()
    }

    private func goBack(_ app: XCUIApplication) {
        app.navigationBars.buttons.element(boundBy: 0).tap()
        Thread.sleep(forTimeInterval: 0.7)
    }

    /// The simulator has a made-up camera, so this covers everything but the sensors.
    func testScanning() {
        screenshotPrefix = "screen-scan"
        let app = XCUIApplication()
        app.launch()
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow While Using App"]
        if allow.waitForExistence(timeout: 5) { allow.tap() }

        app.tabBars.buttons["Tools"].tap()
        openTool("scan", in: app)
        keepScreenshot(of: app)
        app.buttons["New scan"].tap()
        let start = app.buttons["Start"]
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: start)
        waitForExpectations(timeout: 20)
        keepScreenshot(of: app)
        start.tap()
        Thread.sleep(forTimeInterval: 8)
        keepScreenshot(of: app)
        app.buttons["Finish"].tap()

        // Toggles are switches to the test, even when they look like buttons.
        let measure = element("Measure", in: app)
        XCTAssertTrue(measure.waitForExistence(timeout: 120), "The scan did not finish")
        Thread.sleep(forTimeInterval: 2)
        keepScreenshot(of: app)
        measure.tap()
        for x in [0.42, 0.58] {
            app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.47)).tap()
            Thread.sleep(forTimeInterval: 1) // Two quick taps would be a double tap.
        }
        XCTAssertTrue(app.buttons["Correct size"].waitForExistence(timeout: 5), "No length after tapping two points")
        element("Color", in: app).tap()
        keepScreenshot(of: app)
    }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    private func drag(_ source: XCUIElement, to target: XCUIElement) {
        source.press(forDuration: 1, thenDragTo: target, withVelocity: .slow, thenHoldForDuration: 0.5)
    }

    private func scroll(_ app: XCUIApplication) {
        let bottom = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.82))
        let top = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15))
        bottom.press(forDuration: 0.05, thenDragTo: top, withVelocity: .slow, thenHoldForDuration: 0.3)
    }

    private func keepScreenshot(of app: XCUIApplication) {
        Thread.sleep(forTimeInterval: 1) // Let animations finish.
        screenshotCount += 1
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "\(screenshotPrefix)-\(screenshotCount)"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }
}
