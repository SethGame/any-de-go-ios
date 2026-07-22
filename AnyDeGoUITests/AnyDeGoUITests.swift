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
        app.buttons["Settings"].tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.switches["Sound effects"].exists)
        XCTAssertTrue(app.switches["Music"].exists)
        XCTAssertTrue(app.switches["Wrong answers cost a life"].exists)
        XCTAssertTrue(app.staticTexts["Animation"].exists)
        app.buttons["Done"].tap()
        XCTAssertTrue(app.navigationBars["Any De Go"].waitForExistence(timeout: 3))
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
        let answerField = app.textFields["Your answer"]
        XCTAssertTrue(answerField.waitForExistence(timeout: 15), "Answer field did not appear")
        XCTAssertTrue(app.buttons["Submit"].waitForExistence(timeout: 15), "Submit button did not appear")
        XCTAssertTrue(app.buttons["Skip"].waitForExistence(timeout: 15), "Skip button did not appear")
        attachScreenshot(named: "gameplay-portrait")

        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(answerField.waitForExistence(timeout: 15), "Answer field disappeared after rotation")
        answerField.tap()
        answerField.typeText("にほんご入力")
        app.buttons["Submit"].tap()
        XCTAssertTrue(
            app.staticTexts["Previous answer: にほんご入力"].waitForExistence(timeout: 15),
            "Submitted Japanese text was not shown after rotation"
        )
        attachScreenshot(named: "gameplay-landscape")
    }

    func testJapaneseLocalizationLaunchArgument() {
        let app = XCUIApplication()
        app.launchArguments += ["-language", "ja"]
        app.launch()
        XCTAssertTrue(app.buttons["読み込む"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["設定"].exists)
    }

    func testAccessibilityTextSizeAndReducedMotionLaunch() {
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
        let app = XCUIApplication()
        app.launch()
        return app
    }

    private func attachScreenshot(named name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
