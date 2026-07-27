import XCTest

@MainActor
final class PerformanceUITests: XCTestCase {
    private struct Metrics {
        let framesPerSecond: Double
        let percentile95: Double
        let hitches: Int
        let frames: Int
        let memoryMiB: Double
        let growthMiB: Double

        init?(_ label: String) {
            let values = Dictionary(
                uniqueKeysWithValues: label.split(separator: ";").compactMap { component in
                    let pair = component.split(separator: "=", maxSplits: 1).map(String.init)
                    return pair.count == 2 ? (pair[0], pair[1]) : nil
                }
            )
            guard
                let framesPerSecond = values["fps"].flatMap(Double.init),
                let percentile95 = values["p95"].flatMap(Double.init),
                let hitches = values["hitches"].flatMap(Int.init),
                let frames = values["frames"].flatMap(Int.init),
                let memoryMiB = values["memoryMB"].flatMap(Double.init),
                let growthMiB = values["growthMB"].flatMap(Double.init)
            else { return nil }
            self.framesPerSecond = framesPerSecond
            self.percentile95 = percentile95
            self.hitches = hitches
            self.frames = frames
            self.memoryMiB = memoryMiB
            self.growthMiB = growthMiB
        }
    }

    override func setUpWithError() throws {
        continueAfterFailure = false
        guard ProcessInfo.processInfo.environment["ANYDEGO_PERFORMANCE"] == "1" else {
            throw XCTSkip("Run with the Performance test plan.")
        }
    }

    func testRenderedFrameBudgetUsesMedianOfThreeWarmedRuns() throws {
        var samples: [Metrics] = []
        for run in 1...3 {
            XCUIDevice.shared.orientation = .landscapeLeft
            let app = XCUIApplication()
            app.launchArguments += [
                "--performance-testing",
                "-seconds", "300",
                "-wrongAnswerPenalty", "NO",
            ]
            app.launch()
            try beginStarterBattle(in: app)

            let metricLabel = app.staticTexts["performance-metrics"]
            XCTAssertTrue(metricLabel.waitForExistence(timeout: 15))
            // Accessibility snapshots briefly suspend simulator rendering. Keep the
            // timed interval query-free so the tester measures the game, not itself.
            RunLoop.current.run(until: Date().addingTimeInterval(13))
            let metrics = Metrics(metricLabel.label)

            let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            screenshot.name = "performance-run-\(run)"
            screenshot.lifetime = .keepAlways
            add(screenshot)
            let resolved = try XCTUnwrap(metrics, "No stable frame sample was published: \(metricLabel.label)")
            XCTAssertGreaterThanOrEqual(resolved.frames, 480)
            samples.append(resolved)
            app.terminate()
        }

        let medianFPS = median(samples.map(\.framesPerSecond))
        let medianP95 = median(samples.map(\.percentile95))
        let medianHitches = median(samples.map { Double($0.hitches) })
        let medianMemory = median(samples.map(\.memoryMiB))
        let medianGrowth = median(samples.map(\.growthMiB))
        let report = "median fps=\(medianFPS), p95=\(medianP95), hitches=\(medianHitches), memory=\(medianMemory) MiB, growth=\(medianGrowth) MiB"
        let json = """
        {
          "medianFramesPerSecond": \(medianFPS),
          "medianPercentile95FrameDurationSeconds": \(medianP95),
          "medianHitchesAtLeast100Milliseconds": \(medianHitches),
          "medianPeakMemoryMiB": \(medianMemory),
          "medianMemoryGrowthMiB": \(medianGrowth),
          "runs": \(samples.count)
        }
        """
        let attachment = XCTAttachment(data: Data(json.utf8), uniformTypeIdentifier: "public.json")
        attachment.name = "performance-metrics.json"
        attachment.lifetime = .keepAlways
        add(attachment)

        XCTAssertGreaterThanOrEqual(medianFPS, 58, report)
        XCTAssertLessThanOrEqual(medianP95, 0.020, report)
        XCTAssertEqual(medianHitches, 0, accuracy: 0.001, report)
        XCTAssertLessThanOrEqual(medianMemory, 250, report)
        XCTAssertLessThanOrEqual(medianGrowth, 15, report)
    }

    private func beginStarterBattle(in app: XCUIApplication) throws {
        let starterDeck = app.staticTexts["Japanese Starter"]
        XCTAssertTrue(starterDeck.waitForExistence(timeout: 15))
        starterDeck.tap()
        let startButton = app.buttons["Start Game"]
        for _ in 0..<6 where !startButton.waitForExistence(timeout: 1) {
            app.swipeUp()
        }
        XCTAssertTrue(startButton.waitForExistence(timeout: 5))
        startButton.tap()
        XCTAssertTrue(app.textFields["answer-field"].waitForExistence(timeout: 15))
    }

    private func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        return sorted[sorted.count / 2]
    }
}
