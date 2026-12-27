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

    func testTricorderMode() {
        screenshotPrefix = "screen-tricorder"
        let app = XCUIApplication()
        app.launchArguments = ["-customPage", "(speed, trueHeading, pressure, userAcceleration, activity, steps)"]
        app.launch()
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow While Using App"]
        if allow.waitForExistence(timeout: 5) { allow.tap() }

        setTricorderMode(on: true, in: app)
        let header = app.staticTexts["MY PAGE"]
        XCTAssertTrue(header.waitForExistence(timeout: 5), "The tricorder look did not turn on")
        Thread.sleep(forTimeInterval: 10) // Fill the acceleration plot.
        keepScreenshot(of: app)
        for tab in ["Location", "Motion", "Phone"] {
            app.tabBars.buttons[tab].tap()
            keepScreenshot(of: app)
        }
        app.buttons["Go to Device"].tap()
        keepScreenshot(of: app)

        app.tabBars.buttons["My page"].tap()
        setTricorderMode(on: false, in: app)
        XCTAssertTrue(header.waitForNonExistence(timeout: 5), "The tricorder look did not turn off")
    }

    private func setTricorderMode(on: Bool, in app: XCUIApplication) {
        app.buttons["Settings"].firstMatch.tap()
        let toggle = app.switches["Tricorder mode"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        if toggle.value as? String != (on ? "1" : "0") {
            // The control sits at the right end of the row.
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        }
        XCTAssertEqual(toggle.value as? String, on ? "1" : "0")
        app.buttons["Done"].firstMatch.tap()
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
