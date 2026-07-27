import XCTest
@testable import AnyDeGo

final class PerformanceBudgetTests: XCTestCase {
    func testPreparedAnswerHotPathBudget() {
        let prepared = AnswerMatcher.prepare("epistemology;theory of knowledge;エピステモロジー")
        let clock = ContinuousClock()
        let start = clock.now
        for index in 0..<10_000 {
            let guess = index.isMultiple(of: 3) ? "epistomology" : "epistemology"
            _ = AnswerMatcher.evaluate(guess: guess, prepared: prepared)
        }
        let duration = start.duration(to: clock.now)
        XCTAssertLessThan(duration, .seconds(1))
    }

    func testLargeDeckRoundBuildingBudget() async throws {
        let cards = (0..<100_000).map { index in
            CardSnapshot(
                id: UUID(),
                prompt: "Prompt \(index)",
                answer: "Answer \(index)",
                definition: "",
                difficulty: index % 8 + 1
            )
        }
        let configuration = GameConfiguration(
            levels: Array(1...8),
            questionLayout: .custom,
            customQuestionCount: 300
        )
        let clock = ContinuousClock()
        let start = clock.now
        let rounds = try await GameBuilder.makeRoundsAsync(cards: cards, configuration: configuration)
        let duration = start.duration(to: clock.now)
        XCTAssertEqual(rounds.count, 300)
        XCTAssertEqual(Set(rounds.map(\.id)).count, 300)
        XCTAssertLessThan(duration, .seconds(2))
    }

    @MainActor
    func testBattleSceneReusesItsNodeGraph() {
        let scene = BattleScene(size: CGSize(width: 1_200, height: 700))
        let nodeCount = scene.diagnosticNodeCount
        let stageIdentifiers = scene.diagnosticStageIdentifiers
        var stageSwitchDurations: [TimeInterval] = []
        for iteration in 0..<1_000 {
            scene.size = CGSize(
                width: iteration.isMultiple(of: 2) ? 1_200 : 844,
                height: iteration.isMultiple(of: 2) ? 700 : 390
            )
            let start = ProcessInfo.processInfo.systemUptime
            scene.setStage(iteration % 4, force: true)
            stageSwitchDurations.append(ProcessInfo.processInfo.systemUptime - start)
            scene.impact(final: iteration == 999)
        }
        XCTAssertEqual(scene.diagnosticNodeCount, nodeCount)
        XCTAssertEqual(scene.diagnosticStageIdentifiers, stageIdentifiers)
#if DEBUG
        let stageSwitchBudget = 0.150
#else
        let stageSwitchBudget = 0.100
#endif
        XCTAssertLessThanOrEqual(
            percentile95(stageSwitchDurations),
            stageSwitchBudget
        )
    }

    @MainActor
    func testAllBundledAudioIsPreparedOnce() {
        AudioController.shared.prepare()
        XCTAssertTrue(AudioController.shared.isPrepared)
        XCTAssertEqual(AudioController.shared.preparedEffectCount, GameSound.allCases.count)
        XCTAssertEqual(AudioController.shared.preparedMusicCount, 4)
        AudioController.shared.prepare()
        XCTAssertEqual(AudioController.shared.preparedEffectCount, GameSound.allCases.count)
    }

    @MainActor
    func testPreparedAudioCanScheduleEveryRoleWithoutFormatMismatch() {
        let controller = AudioController.shared
        controller.prepare()
        for sound in GameSound.allCases {
            controller.play(sound)
        }
        for stage in 0..<4 {
            controller.startMusic(stage: stage)
        }
        controller.stopMusic()
    }

    @MainActor
    func testSubmitToFeedbackSchedulingP95Budget() {
        let rounds = (0..<300).map { index in
            CardSnapshot(
                id: UUID(),
                prompt: "Prompt \(index)",
                answer: "answer",
                definition: "",
                difficulty: index % 8 + 1
            )
        }
        let session = GameSessionController(
            rounds: rounds,
            configuration: .init(
                levels: Array(1...8),
                questionLayout: .custom,
                customQuestionCount: 300,
                secondsPerQuestion: 300,
                lives: 20
            )
        )
        let scene = BattleScene(size: CGSize(width: 844, height: 390))
        AudioController.shared.prepare()
        session.start()
        var durations: [TimeInterval] = []
        while let card = session.currentCard, let token = session.currentRoundToken {
            let start = ProcessInfo.processInfo.systemUptime
            XCTAssertTrue(session.submit(card.answer, for: token).correct)
            scene.impact(final: session.isFinished)
            AudioController.shared.play(session.isFinished ? .finalExplosion : .correct)
            durations.append(ProcessInfo.processInfo.systemUptime - start)
        }
        XCTAssertEqual(durations.count, 300)
#if DEBUG
        let feedbackBudget = 0.100
#else
        let feedbackBudget = 0.075
#endif
        XCTAssertLessThanOrEqual(
            percentile95(durations),
            feedbackBudget
        )
    }

    private func percentile95(_ values: [TimeInterval]) -> TimeInterval {
        let sorted = values.sorted()
        return sorted[min(sorted.count - 1, Int(Double(sorted.count - 1) * 0.95))]
    }
}
