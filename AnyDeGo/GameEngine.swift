import Foundation
import Observation

enum DifficultyMode: String, CaseIterable, Identifiable, Sendable {
    case normal, hard, veryHard, extreme, custom
    var id: String { rawValue }
    var defaultLevels: [Int] {
        switch self {
        case .normal: [1, 2, 3, 4]
        case .hard: [2, 3, 4, 5]
        case .veryHard: [3, 4, 5, 6]
        case .extreme: [4, 5, 6, 7]
        case .custom: []
        }
    }
}

enum QuestionLayout: String, CaseIterable, Identifiable, Sendable {
    case seven, ten, sixteen, custom
    var id: String { rawValue }
    var total: Int? {
        switch self { case .seven: 7; case .ten: 10; case .sixteen: 16; case .custom: nil }
    }
    var distribution: [Int]? {
        switch self { case .seven: [2, 2, 2, 1]; case .ten: [3, 3, 3, 1]; case .sixteen: [5, 5, 5, 1]; case .custom: nil }
    }
}

enum SkipPolicy: String, CaseIterable, Identifiable, Sendable {
    case oncePerLevel, unlimited, off
    var id: String { rawValue }
}

struct GameConfiguration: Sendable {
    var levels: [Int]
    var questionLayout: QuestionLayout
    var customQuestionCount: Int
    var secondsPerQuestion: Int
    var lives: Int
    var wrongAnswerPenalty: Bool
    var skipPolicy: SkipPolicy
    var promptGrowthEnabled: Bool

    init(
        levels: [Int] = [1, 2, 3, 4], questionLayout: QuestionLayout = .seven,
        customQuestionCount: Int = 10, secondsPerQuestion: Int = 15, lives: Int = 3,
        wrongAnswerPenalty: Bool = false, skipPolicy: SkipPolicy = .oncePerLevel,
        promptGrowthEnabled: Bool = true
    ) {
        self.levels = Array(Set(levels.filter { (1...8).contains($0) })).sorted()
        self.questionLayout = questionLayout
        self.customQuestionCount = min(max(customQuestionCount, 1), 300)
        self.secondsPerQuestion = min(max(secondsPerQuestion, 3), 300)
        self.lives = min(max(lives, 1), 20)
        self.wrongAnswerPenalty = wrongAnswerPenalty
        self.skipPolicy = skipPolicy
        self.promptGrowthEnabled = promptGrowthEnabled
    }
}

enum RoundStatus: String, Codable, Sendable { case correct, wrong, skipped, timedOut }

struct RoundResult: Identifiable, Sendable {
    let id = UUID()
    let card: CardSnapshot
    let guess: String
    let status: RoundStatus
    let level: Int
    let almost: Bool
}

struct AnswerEvaluation: Equatable, Sendable {
    let correct: Bool
    let almost: Bool
}

struct GameRoundToken: Equatable, Sendable {
    let cardID: CardSnapshot.ID
    fileprivate let attemptID: UUID
}

struct PreparedAnswers: Equatable, Sendable {
    let normalized: [String]
    let compact: [String]
}

enum AnswerMatcher {
    static func normalize(_ value: String) -> String {
        let folded = value.precomposedStringWithCompatibilityMapping
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let punctuation = CharacterSet.punctuationCharacters.union(.symbols)
        let scalars = folded.unicodeScalars.filter { !punctuation.contains($0) }
        let compact = String(String.UnicodeScalarView(scalars)).split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        return String(compact.unicodeScalars.map { scalar in
            let value = scalar.value
            return (0x30A1...0x30F6).contains(value) ? Character(UnicodeScalar(value - 0x60)!) : Character(scalar)
        })
    }

    static func prepare(_ accepted: String) -> PreparedAnswers {
        var seen = Set<String>()
        let normalized = accepted.split(separator: ";").compactMap { raw -> String? in
            let answer = normalize(String(raw))
            return !answer.isEmpty && seen.insert(answer).inserted ? answer : nil
        }
        return PreparedAnswers(
            normalized: normalized,
            compact: normalized.map { $0.replacingOccurrences(of: " ", with: "") }
        )
    }

    static func evaluate(guess: String, accepted: String) -> AnswerEvaluation {
        evaluate(guess: guess, prepared: prepare(accepted))
    }

    static func evaluate(guess: String, prepared: PreparedAnswers) -> AnswerEvaluation {
        let normalizedGuess = normalize(guess)
        if prepared.normalized.contains(normalizedGuess) {
            return .init(correct: true, almost: false)
        }
        let compactGuess = normalizedGuess.replacingOccurrences(of: " ", with: "")
        let near = prepared.compact.contains { candidate in
            let left = compactGuess
            let right = candidate
            guard min(left.count, right.count) >= 4, abs(left.count - right.count) <= 2 else { return false }
            // Long imported answers can still be compared exactly, but a typo hint
            // is not worth allocating two very large grapheme arrays on submission.
            guard max(left.count, right.count) <= 512 else { return false }
            let threshold = max(left.count, right.count) >= 8 ? 2 : 1
            return boundedEditDistance(left, right, limit: threshold) <= threshold
        }
        return .init(correct: false, almost: near)
    }

    private static func boundedEditDistance(_ left: String, _ right: String, limit: Int) -> Int {
        let a = Array(left)
        let b = Array(right)
        guard abs(a.count - b.count) <= limit else { return limit + 1 }
        guard !a.isEmpty else { return min(b.count, limit + 1) }
        guard !b.isEmpty else { return min(a.count, limit + 1) }

        let sentinel = limit + 1
        var previous = [Int](repeating: sentinel, count: b.count + 1)
        var current = [Int](repeating: sentinel, count: b.count + 1)
        for index in 0...min(b.count, limit) { previous[index] = index }

        for (leftIndex, leftCharacter) in a.enumerated() {
            let row = leftIndex + 1
            let lower = max(1, row - limit)
            let upper = min(b.count, row + limit)
            current[0] = row <= limit ? row : sentinel
            if lower > 1 { current[lower - 1] = sentinel }

            var rowMinimum = sentinel
            if lower <= upper {
                for column in lower...upper {
                    current[column] = min(
                        current[column - 1] + 1,
                        previous[column] + 1,
                        previous[column - 1] + (leftCharacter == b[column - 1] ? 0 : 1)
                    )
                    rowMinimum = min(rowMinimum, current[column])
                }
            }
            if upper < b.count { current[upper + 1] = sentinel }
            guard rowMinimum <= limit else { return sentinel }
            swap(&previous, &current)
        }
        return min(previous[b.count], sentinel)
    }
}

enum GameBuildError: LocalizedError {
    case noLevels, notEnoughCards(required: Int, available: Int)
    var errorDescription: String? {
        switch self {
        case .noLevels: String(localized: "Select at least one difficulty level.")
        case let .notEnoughCards(required, available): String(localized: "This setup needs \(required) unique cards; \(available) are available.")
        }
    }
}

enum GameBuilder {
    static func makeRounds(cards: [CardSnapshot], configuration: GameConfiguration) throws -> [CardSnapshot] {
        var random = SystemRandomNumberGenerator()
        return try makeRounds(cards: cards, configuration: configuration, using: &random)
    }

    static func makeRoundsAsync(
        cards: [CardSnapshot],
        configuration: GameConfiguration
    ) async throws -> [CardSnapshot] {
        try await Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            return try makeRounds(cards: cards, configuration: configuration)
        }.value
    }

    static func makeRounds<R: RandomNumberGenerator>(
        cards: [CardSnapshot],
        configuration: GameConfiguration,
        using random: inout R
    ) throws -> [CardSnapshot] {
        let levels = configuration.levels.sorted()
        guard !levels.isEmpty else { throw GameBuildError.noLevels }
        try Task.checkCancellation()
        let unique = uniqueCards(cards)
        let buckets = Dictionary(grouping: unique, by: \.difficulty)
        if configuration.questionLayout == .custom {
            let eligible = unique.filter { levels.contains($0.difficulty) }.shuffled(using: &random)
            guard eligible.count >= configuration.customQuestionCount else {
                throw GameBuildError.notEnoughCards(required: configuration.customQuestionCount, available: eligible.count)
            }
            return Array(eligible.prefix(configuration.customQuestionCount))
        }

        let total = configuration.questionLayout.total ?? 0
        let presetDistribution = configuration.questionLayout.distribution ?? []
        let distribution: [Int]
        if levels.count == 4 { distribution = presetDistribution }
        else {
            let base = levels.isEmpty ? 0 : total / levels.count, remainder = levels.isEmpty ? 0 : total % levels.count
            distribution = levels.indices.map { base + ($0 < remainder ? 1 : 0) }
        }
        var rounds: [CardSnapshot] = []
        for (index, level) in levels.enumerated() {
            try Task.checkCancellation()
            let target = index < distribution.count ? distribution[index] : 0
            let pool = buckets[level] ?? []
            guard !pool.isEmpty || target == 0 else { continue }
            rounds.append(contentsOf: cycled(pool, count: target, using: &random))
        }
        if rounds.count < total {
            let eligible = unique.filter { levels.contains($0.difficulty) }
            guard !eligible.isEmpty else { throw GameBuildError.notEnoughCards(required: total, available: 0) }
            rounds.append(contentsOf: cycled(eligible, count: total - rounds.count, avoiding: rounds.last?.id, using: &random))
        }
        guard !rounds.isEmpty else { throw GameBuildError.notEnoughCards(required: configuration.questionLayout.total ?? 1, available: 0) }
        return Array(rounds.prefix(total))
    }

    private static func uniqueCards(_ cards: [CardSnapshot]) -> [CardSnapshot] {
        var seen = Set<UUID>()
        return cards.filter { seen.insert($0.id).inserted }
    }

    private static func cycled<R: RandomNumberGenerator>(
        _ cards: [CardSnapshot],
        count: Int,
        avoiding initialPreviousID: UUID? = nil,
        using random: inout R
    ) -> [CardSnapshot] {
        guard !cards.isEmpty, count > 0 else { return [] }
        var output: [CardSnapshot] = []
        var previousID = initialPreviousID
        while output.count < count {
            var cycle = cards.shuffled(using: &random)
            if cycle.count > 1, cycle.first?.id == previousID { cycle.swapAt(0, 1) }
            let remaining = count - output.count
            output.append(contentsOf: cycle.prefix(remaining))
            previousID = output.last?.id
        }
        return output
    }
}

@MainActor
protocol GameTimerToken: AnyObject {
    func cancel()
}

@MainActor
protocol GameClock: AnyObject {
    var now: TimeInterval { get }
    func scheduleRepeating(every interval: TimeInterval, action: @escaping @MainActor @Sendable () -> Void) -> any GameTimerToken
}

@MainActor
private final class FoundationGameTimerToken: GameTimerToken {
    private var timer: Timer?

    init(timer: Timer) { self.timer = timer }

    func cancel() {
        timer?.invalidate()
        timer = nil
    }
}

@MainActor
final class FoundationGameClock: GameClock {
    var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    func scheduleRepeating(every interval: TimeInterval, action: @escaping @MainActor @Sendable () -> Void) -> any GameTimerToken {
        let timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { _ in
            Task { @MainActor in action() }
        }
        return FoundationGameTimerToken(timer: timer)
    }
}

@MainActor @Observable
final class GameSessionController {
    let configuration: GameConfiguration
    private(set) var rounds: [CardSnapshot]
    private(set) var index = 0
    private(set) var score = 0
    private(set) var lives: Int
    private(set) var secondsLeft: Int
    private(set) var results: [RoundResult] = []
    private(set) var previousWrongAnswer = ""
    private(set) var almost = false
    private(set) var isPaused = false
    private(set) var isFinished = false
    private(set) var pendingRetry: RoundResult?
    private var skippedLevels = Set<Int>()
    private let clock: any GameClock
    private let replacementSelector: @MainActor ([CardSnapshot]) -> CardSnapshot?
    private let preparedAnswers: [UUID: PreparedAnswers]
    private var timer: (any GameTimerToken)?
    private var deadline: TimeInterval?
    private var remainingTime: TimeInterval
    private var attemptID = UUID()

    init(
        rounds: [CardSnapshot],
        configuration: GameConfiguration,
        clock: any GameClock = FoundationGameClock(),
        replacementSelector: @escaping @MainActor ([CardSnapshot]) -> CardSnapshot? = { $0.randomElement() }
    ) {
        self.rounds = rounds
        self.configuration = configuration
        self.clock = clock
        self.replacementSelector = replacementSelector
        self.preparedAnswers = Dictionary(
            rounds.map { ($0.id, AnswerMatcher.prepare($0.answer)) },
            uniquingKeysWith: { first, _ in first }
        )
        self.lives = configuration.lives
        self.secondsLeft = configuration.secondsPerQuestion
        self.remainingTime = TimeInterval(configuration.secondsPerQuestion)
    }

    var currentCard: CardSnapshot? { isFinished || index >= rounds.count ? nil : rounds[index] }
    var currentRoundToken: GameRoundToken? {
        currentCard.map { GameRoundToken(cardID: $0.id, attemptID: attemptID) }
    }
    var progress: Double { rounds.isEmpty ? 0 : Double(index) / Double(rounds.count) }
    var canSkip: Bool {
        guard let level = currentCard?.difficulty else { return false }
        return switch configuration.skipPolicy {
        case .off: false
        case .unlimited: true
        case .oncePerLevel: !skippedLevels.contains(level)
        }
    }

    func start() {
        isPaused = false
        restartTimer()
    }

    func submit(_ guess: String) -> AnswerEvaluation {
        submit(guess, for: currentRoundToken)
    }

    func submit(_ guess: String, for expectedCardID: UUID?) -> AnswerEvaluation {
        guard currentCard?.id == expectedCardID else {
            return .init(correct: false, almost: false)
        }
        return submit(guess, for: currentRoundToken)
    }

    func submit(_ guess: String, for expectedRound: GameRoundToken?) -> AnswerEvaluation {
        guard !isPaused,
              pendingRetry == nil,
              let card = currentCard,
              expectedRound == currentRoundToken
        else { return .init(correct: false, almost: false) }
        if let deadline, clock.now >= deadline {
            resolve(card: card, guess: "", status: .timedOut, almost: false)
            return .init(correct: false, almost: false)
        }

        let signpost = GameplaySignposts.begin("AnswerEvaluation")
        let prepared = preparedAnswers[card.id] ?? AnswerMatcher.prepare(card.answer)
        let evaluation = AnswerMatcher.evaluate(guess: guess, prepared: prepared)
        GameplaySignposts.end("AnswerEvaluation", signpost)
        if evaluation.correct {
            resolve(card: card, guess: guess, status: .correct, almost: false)
        } else if configuration.wrongAnswerPenalty {
            resolve(card: card, guess: guess, status: .wrong, almost: evaluation.almost)
        } else {
            previousWrongAnswer = guess
            almost = evaluation.almost
        }
        return evaluation
    }

    func skip() {
        guard !isPaused, pendingRetry == nil, canSkip, let card = currentCard else { return }
        if configuration.skipPolicy == .oncePerLevel { skippedLevels.insert(card.difficulty) }
        resolve(card: card, guess: "", status: .skipped, almost: false)
    }

    func pause() {
        if let deadline {
            remainingTime = max(0, deadline - clock.now)
            secondsLeft = max(0, Int(ceil(remainingTime)))
        }
        deadline = nil
        timer?.cancel()
        timer = nil
        isPaused = true
    }

    func resume() { guard !isFinished, pendingRetry == nil else { return }; isPaused = false; restartTimer(resetSeconds: false) }

    func continueAfterMiss() {
        guard let retry = pendingRetry, lives > 0 else { return }
        var seen = Set<UUID>()
        let alternatives = rounds.filter {
            $0.difficulty == retry.level && $0.id != retry.card.id && seen.insert($0.id).inserted
        }
        if let replacement = replacementSelector(alternatives) { rounds[index] = replacement }
        attemptID = UUID()
        pendingRetry = nil; isPaused = false; restartTimer()
    }

    private func restartTimer(resetSeconds: Bool = true) {
        timer?.cancel()
        if resetSeconds {
            remainingTime = TimeInterval(configuration.secondsPerQuestion)
            secondsLeft = configuration.secondsPerQuestion
        }
        deadline = clock.now + remainingTime
        timer = clock.scheduleRepeating(every: 1) { [weak self] in
            self?.tick()
        }
    }

    private func tick() {
        guard !isPaused, pendingRetry == nil, let card = currentCard, let deadline else { return }
        remainingTime = max(0, deadline - clock.now)
        secondsLeft = max(0, Int(ceil(remainingTime)))
        if remainingTime <= 0 {
            resolve(card: card, guess: "", status: .timedOut, almost: false)
        }
    }

    private func resolve(card: CardSnapshot, guess: String, status: RoundStatus, almost: Bool) {
        guard !isFinished, pendingRetry == nil, currentCard?.id == card.id else { return }
        timer?.cancel(); timer = nil; deadline = nil
        if status == .correct { score += 1 }
        if status == .wrong || status == .timedOut { lives -= 1 }
        let result = RoundResult(card: card, guess: guess, status: status, level: card.difficulty, almost: almost)
        results.append(result)
        previousWrongAnswer = ""; self.almost = false
        if status == .wrong || status == .timedOut {
            if lives <= 0 { isFinished = true }
            else { pendingRetry = result; isPaused = true }
            return
        }
        index += 1
        if index >= rounds.count || lives <= 0 {
            isFinished = true
        } else {
            attemptID = UUID()
            restartTimer()
        }
    }
}
