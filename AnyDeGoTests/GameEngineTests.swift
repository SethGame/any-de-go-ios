import XCTest
@testable import AnyDeGo

final class GameEngineTests: XCTestCase {
    func testJapaneseNormalizationCompatibilityAndAlternatives() {
        XCTAssertEqual(AnswerMatcher.normalize(" カンジ！ "), "かんじ")
        XCTAssertEqual(AnswerMatcher.normalize("ＡＢＣ  Test"), "abc test")
        XCTAssertTrue(AnswerMatcher.evaluate(guess: "べんきょう", accepted: "勉強;ベンキョウ").correct)
    }

    func testNearMatchIsHintOnly() {
        let result = AnswerMatcher.evaluate(guess: "epistomology", accepted: "epistemology")
        XCTAssertFalse(result.correct)
        XCTAssertTrue(result.almost)
    }

    func testConfigurationClampsRulesAndFiltersLevels() {
        let configuration = GameConfiguration(
            levels: [8, 1, 8, 0, 9],
            questionLayout: .custom,
            customQuestionCount: 500,
            secondsPerQuestion: 1,
            lives: 99
        )
        XCTAssertEqual(configuration.levels, [1, 8])
        XCTAssertEqual(configuration.customQuestionCount, 300)
        XCTAssertEqual(configuration.secondsPerQuestion, 3)
        XCTAssertEqual(configuration.lives, 20)
    }

    func testPresetDistributionsAreExactAndDeterministic() throws {
        let cards = (1...4).flatMap { level in
            (1...6).map { index in card("L\(level)-\(index)", difficulty: level) }
        }
        let cases: [(QuestionLayout, [Int])] = [
            (.seven, [2, 2, 2, 1]),
            (.ten, [3, 3, 3, 1]),
            (.sixteen, [5, 5, 5, 1]),
        ]
        for (layout, expected) in cases {
            var firstRandom = SeededRandomNumberGenerator(seed: 42)
            var secondRandom = SeededRandomNumberGenerator(seed: 42)
            let configuration = GameConfiguration(questionLayout: layout)
            let first = try GameBuilder.makeRounds(cards: cards, configuration: configuration, using: &firstRandom)
            let second = try GameBuilder.makeRounds(cards: cards, configuration: configuration, using: &secondRandom)
            XCTAssertEqual(first.map(\.id), second.map(\.id))
            XCTAssertEqual((1...4).map { level in first.filter { $0.difficulty == level }.count }, expected)
        }
    }

    func testPresetCyclesOnlyWhenBucketIsShort() throws {
        let cards = (1...4).map { card("P\($0)", difficulty: $0) }
        var random = SeededRandomNumberGenerator(seed: 7)
        let rounds = try GameBuilder.makeRounds(cards: cards, configuration: .init(questionLayout: .ten), using: &random)
        XCTAssertEqual(rounds.count, 10)
        XCTAssertEqual(rounds.filter { $0.difficulty == 4 }.count, 1)
        XCTAssertEqual(Set(rounds.filter { $0.difficulty == 1 }.map(\.id)).count, 1)
    }

    func testCustomLayoutRequiresEnoughUniqueCards() {
        let duplicate = card("P", difficulty: 1)
        let cards = [duplicate, duplicate]
        XCTAssertThrowsError(
            try GameBuilder.makeRounds(
                cards: cards,
                configuration: .init(levels: [1], questionLayout: .custom, customQuestionCount: 2)
            )
        ) { error in
            guard case let GameBuildError.notEnoughCards(required, available) = error else {
                return XCTFail("Unexpected error: \(error)")
            }
            XCTAssertEqual(required, 2)
            XCTAssertEqual(available, 1)
        }
    }

    @MainActor
    func testForgivingWrongAnswerKeepsPromptTimerAndLife() {
        let clock = ManualGameClock()
        let target = card("光", answer: "ひかり", difficulty: 1)
        let session = GameSessionController(
            rounds: [target],
            configuration: .init(levels: [1], secondsPerQuestion: 5, wrongAnswerPenalty: false),
            clock: clock
        )
        session.start()
        clock.fire()
        _ = session.submit("ひがり")
        XCTAssertEqual(session.lives, 3)
        XCTAssertEqual(session.index, 0)
        XCTAssertEqual(session.secondsLeft, 4)
        XCTAssertEqual(session.currentCard?.id, target.id)
        XCTAssertFalse(session.previousWrongAnswer.isEmpty)
    }

    @MainActor
    func testPenalizedMissRevealsAnswerAndUsesInjectedReplacement() {
        let clock = ManualGameClock()
        let first = card("one", difficulty: 1)
        let second = card("two", difficulty: 1)
        let session = GameSessionController(
            rounds: [first, second],
            configuration: .init(levels: [1], wrongAnswerPenalty: true),
            clock: clock,
            replacementSelector: { $0.first }
        )
        session.start()
        _ = session.submit("wrong")
        XCTAssertEqual(session.lives, 2)
        XCTAssertEqual(session.pendingRetry?.card.id, first.id)
        XCTAssertEqual(session.pendingRetry?.status, .wrong)
        session.continueAfterMiss()
        XCTAssertNil(session.pendingRetry)
        XCTAssertEqual(session.currentCard?.id, second.id)
    }

    @MainActor
    func testTimeoutPauseResumeAndLifeExhaustion() {
        let clock = ManualGameClock()
        let session = GameSessionController(
            rounds: [card("one", difficulty: 1)],
            configuration: .init(levels: [1], secondsPerQuestion: 3, lives: 1),
            clock: clock
        )
        session.start()
        clock.fire()
        session.pause()
        clock.fire()
        XCTAssertEqual(session.secondsLeft, 2)
        session.resume()
        clock.fire(times: 2)
        XCTAssertEqual(session.results.last?.status, .timedOut)
        XCTAssertEqual(session.lives, 0)
        XCTAssertTrue(session.isFinished)
    }

    @MainActor
    func testSkipPoliciesAndScoring() {
        let cards = [card("one", difficulty: 1), card("two", difficulty: 1)]
        let once = GameSessionController(
            rounds: cards,
            configuration: .init(levels: [1], skipPolicy: .oncePerLevel),
            clock: ManualGameClock()
        )
        XCTAssertTrue(once.canSkip)
        once.skip()
        XCTAssertFalse(once.canSkip)
        XCTAssertEqual(once.results.first?.status, .skipped)
        XCTAssertEqual(once.lives, 3)

        let scoring = GameSessionController(
            rounds: [card("three", answer: "answer", difficulty: 1)],
            configuration: .init(levels: [1]),
            clock: ManualGameClock()
        )
        XCTAssertTrue(scoring.submit("answer").correct)
        XCTAssertEqual(scoring.score, 1)
        XCTAssertTrue(scoring.isFinished)
    }

    @MainActor
    func testDeadlineWinsBeforeDelayedTimerCallback() {
        let clock = ManualGameClock()
        let target = card("deadline", answer: "answer", difficulty: 1)
        let session = GameSessionController(
            rounds: [target],
            configuration: .init(levels: [1], secondsPerQuestion: 3, lives: 1),
            clock: clock
        )
        session.start()
        clock.advance(by: 3, firingTimer: false)
        XCTAssertFalse(session.submit("answer", for: target.id).correct)
        XCTAssertEqual(session.results.map(\.status), [.timedOut])
        XCTAssertTrue(session.isFinished)
    }

    @MainActor
    func testDuplicateSubmissionForResolvedCardIsIgnored() {
        let first = card("first", answer: "answer", difficulty: 1)
        let second = card("second", answer: "answer", difficulty: 1)
        let session = GameSessionController(
            rounds: [first, second],
            configuration: .init(levels: [1]),
            clock: ManualGameClock()
        )
        session.start()
        XCTAssertTrue(session.submit("answer", for: first.id).correct)
        XCTAssertFalse(session.submit("answer", for: first.id).correct)
        XCTAssertEqual(session.score, 1)
        XCTAssertEqual(session.index, 1)
        XCTAssertEqual(session.results.count, 1)
        XCTAssertEqual(session.currentCard?.id, second.id)
    }

    @MainActor
    func testStaleAttemptTokenCannotResolveConsecutiveRepeatedCard() {
        let repeated = card("repeat", answer: "answer", difficulty: 1)
        let session = GameSessionController(
            rounds: [repeated, repeated],
            configuration: .init(
                levels: [1],
                questionLayout: .custom,
                customQuestionCount: 2
            ),
            clock: ManualGameClock()
        )
        session.start()
        let firstToken = session.currentRoundToken
        XCTAssertTrue(session.submit(repeated.answer, for: firstToken).correct)
        XCTAssertFalse(session.submit(repeated.answer, for: firstToken).correct)
        XCTAssertEqual(session.score, 1)
        XCTAssertEqual(session.index, 1)

        let secondToken = session.currentRoundToken
        XCTAssertNotEqual(firstToken, secondToken)
        XCTAssertTrue(session.submit(repeated.answer, for: secondToken).correct)
        XCTAssertEqual(session.score, 2)
        XCTAssertTrue(session.isFinished)
    }

    private func card(_ prompt: String, answer: String = "answer", difficulty: Int) -> CardSnapshot {
        CardSnapshot(id: UUID(), prompt: prompt, answer: answer, definition: "", difficulty: difficulty)
    }
}

private struct SeededRandomNumberGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58476D1CE4E5B9
        value = (value ^ (value >> 27)) &* 0x94D049BB133111EB
        return value ^ (value >> 31)
    }
}

@MainActor
private final class ManualGameClock: GameClock {
    private var action: (@MainActor @Sendable () -> Void)?
    private var interval: TimeInterval = 1
    private(set) var now: TimeInterval = 0

    func scheduleRepeating(
        every interval: TimeInterval,
        action: @escaping @MainActor @Sendable () -> Void
    ) -> any GameTimerToken {
        self.interval = interval
        self.action = action
        return Token(clock: self)
    }

    func fire(times: Int = 1) {
        for _ in 0..<times {
            now += interval
            action?()
        }
    }

    func advance(by duration: TimeInterval, firingTimer: Bool) {
        now += duration
        if firingTimer { action?() }
    }

    private final class Token: GameTimerToken {
        weak var clock: ManualGameClock?

        init(clock: ManualGameClock) { self.clock = clock }
        func cancel() { clock?.action = nil }
    }
}
