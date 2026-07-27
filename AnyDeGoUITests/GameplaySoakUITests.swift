import XCTest

@MainActor
final class GameplaySoakUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
        guard ProcessInfo.processInfo.environment["ANYDEGO_STRESS"] == "1" else {
            throw XCTSkip("Run with the Stress test plan.")
        }
    }

    func testThreeHundredQuestionsAndThreeReplaysWithLifecycleChanges() {
        let app = XCUIApplication()
        app.launchArguments += [
            "--automated-soak",
            "--performance-testing",
            "-seconds", "300",
        ]
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        XCTAssertTrue(app.textFields["answer-field"].waitForExistence(timeout: 20))

        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(app.textFields["answer-field"].waitForExistence(timeout: 10))
        XCUIDevice.shared.press(.home)
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        app.activate()
        XCTAssertTrue(app.textFields["answer-field"].waitForExistence(timeout: 15))
        XCUIDevice.shared.orientation = .portrait

        let completion = app.staticTexts["soak-complete"]
        XCTAssertTrue(
            completion.waitForExistence(timeout: 180),
            "The generated 1,200-question animation/audio soak did not finish."
        )
        let values = Dictionary(
            uniqueKeysWithValues: completion.label.split(separator: ";").compactMap { component in
                let pair = component.split(separator: "=", maxSplits: 1).map(String.init)
                return pair.count == 2 ? (pair[0], pair[1]) : nil
            }
        )
        let peak = values["peakMB"].flatMap(Double.init) ?? .infinity
        let growth = values["growthMB"].flatMap(Double.init) ?? .infinity
        XCTAssertLessThanOrEqual(peak, 250, completion.label)
        XCTAssertLessThanOrEqual(growth, 15, completion.label)

        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = "gameplay-soak-complete"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }
}
