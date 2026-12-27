import XCTest

/// Scrolls through the whole screen and keeps a screenshot of each part.
final class ScreenshotTests: XCTestCase {
    @MainActor
    func testScreenshots() {
        let app = XCUIApplication()
        app.launch()

        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow While Using App"]
        if allow.waitForExistence(timeout: 5) { allow.tap() }

        // The workflow simulates movement, so the speed caption should turn into an accuracy.
        let hasSpeed = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '±'")).firstMatch
        _ = hasSpeed.waitForExistence(timeout: 20)

        let list = app.collectionViews.firstMatch
        XCTAssertTrue(list.exists)
        for page in 1...5 {
            let screenshot = XCTAttachment(screenshot: app.screenshot())
            screenshot.name = "screen-\(page)"
            screenshot.lifetime = .keepAlways
            add(screenshot)
            let bottom = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.88))
            let top = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.18))
            bottom.press(forDuration: 0.05, thenDragTo: top, withVelocity: .slow, thenHoldForDuration: 0.3)
        }
        XCTAssertTrue(app.switches["Microphone level"].exists, "Did not reach the end of the list")
    }
}
