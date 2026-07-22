import XCTest

@MainActor
final class AnyDeGoUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testLaunchShowsAccessibleLibraryActions() {
        let app = launch()
        XCTAssertTrue(app.navigationBars["Any De Go"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["Import"].exists)
        XCTAssertTrue(app.buttons["Settings"].exists)
        XCTAssertTrue(app.staticTexts["Japanese Starter"].waitForExistence(timeout: 5))
    }

    func testSettingsExposeAudioRulesAndReducedMotion() {
        let app = launch()
        let settingsButton = app.buttons["Settings"]
        XCTAssertTrue(settingsButton.waitForExistence(timeout: 15), "Settings button did not appear")
        settingsButton.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 15), "Settings did not open")
        XCTAssertTrue(reveal(app.switches["Wrong answers cost a life"], in: app), "Game rule toggle was not available")
        XCTAssertTrue(reveal(app.switches["Sound effects"], in: app), "Sound effects toggle was not available")
        XCTAssertTrue(reveal(app.switches["Music"], in: app), "Music toggle was not available")
        XCTAssertTrue(reveal(app.staticTexts["Animation"], in: app), "Animation setting was not available")
        app.buttons["Done"].tap()
        XCTAssertTrue(app.navigationBars["Any De Go"].waitForExistence(timeout: 15), "Settings did not close")
    }

    func testStarterDeckGameInPortraitAndLandscape() {
        let app = launch()
        XCUIDevice.shared.orientation = .portrait
        let starterDeck = app.staticTexts["Japanese Starter"]
        XCTAssertTrue(starterDeck.waitForExistence(timeout: 15), "Starter deck did not appear")
        starterDeck.tap()
        XCTAssertTrue(app.navigationBars["Japanese Starter"].waitForExistence(timeout: 15), "Game setup did not open")
        let startButton = app.buttons["Start Game"]
        XCTAssertTrue(startButton.waitForExistence(timeout: 15), "Start button did not appear")
        startButton.tap()
        let answerField = app.textFields["answer-field"]
        XCTAssertTrue(answerField.waitForExistence(timeout: 15), "Answer field did not appear")
        XCTAssertTrue(app.buttons["Submit"].waitForExistence(timeout: 15), "Submit button did not appear")
        XCTAssertTrue(app.buttons["Skip"].waitForExistence(timeout: 15), "Skip button did not appear")
        attachScreenshot(named: "gameplay-portrait")

        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(answerField.waitForExistence(timeout: 15), "Answer field disappeared after rotation")
        answerField.tap()
        answerField.typeText("にほんご入力")
        let enteredText = NSPredicate(format: "value == %@", "にほんご入力")
        expectation(for: enteredText, evaluatedWith: answerField)
        waitForExpectations(timeout: 15)
        app.buttons["Submit"].tap()
        let previousAnswer = app.staticTexts["previous-answer"]
        XCTAssertTrue(
            previousAnswer.waitForExistence(timeout: 15),
            "Submitted Japanese text was not shown after rotation"
        )
        XCTAssertTrue(previousAnswer.label.contains("にほんご入力"))
        attachScreenshot(named: "gameplay-landscape")
    }

    func testJapaneseLocalizationLaunchArgument() {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments += ["-language", "ja"]
        app.launch()
        XCTAssertTrue(app.buttons["読み込む"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["設定"].exists)
    }

    func testAccessibilityTextSizeAndReducedMotionLaunch() {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments += [
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityExtraExtraExtraLarge",
            "-UIAccessibilityReduceMotionEnabled", "YES",
        ]
        app.launch()
        XCTAssertTrue(app.navigationBars["Any De Go"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["Import"].isHittable)
    }

    private func launch() -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        // Keep UI performance from consuming a live round while a clean CI simulator
        // boots, rotates, and brings up its first keyboard.
        app.launchArguments += ["-seconds", "300", "-wrongAnswerPenalty", "NO"]
        app.launch()
        return app
    }

    private func attachScreenshot(named name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func reveal(_ element: XCUIElement, in app: XCUIApplication) -> Bool {
        for _ in 0..<4 {
            if element.waitForExistence(timeout: 2) { return true }
            app.swipeUp()
        }
        return element.waitForExistence(timeout: 2)
    }
}
