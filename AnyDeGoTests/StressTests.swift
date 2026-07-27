import SwiftData
import XCTest
@testable import AnyDeGo

final class StressTests: XCTestCase {
    func testTenThousandDelimitedFuzzRowsRoundTrip() throws {
        try requireStressRun()
        for delimiter: Character in [",", "\t"] {
            var generator = StressSeededGenerator(state: delimiter == "," ? 0xC5C5 : 0x7575)
            var encoded = "\u{feff}\"prompt\"\(delimiter)\"answer\"\(delimiter)\"definition\"\r\n"
            var expected: [(String, String, String)] = []
            expected.reserveCapacity(5_000)
            for row in 0..<5_000 {
                let prompt = "P\(row)-" + fuzzField(using: &generator, delimiter: delimiter)
                let answer = "A\(row)-" + fuzzField(using: &generator, delimiter: delimiter)
                let definition = fuzzField(using: &generator, delimiter: delimiter)
                expected.append((prompt, answer, definition))
                encoded += [prompt, answer, definition]
                    .map(quotedDelimitedField)
                    .joined(separator: String(delimiter))
                encoded += row.isMultiple(of: 2) ? "\r\n" : "\n"
            }

            let url = try temporaryFile(
                extension: delimiter == "," ? "csv" : "tsv",
                data: Data(encoded.utf8)
            )
            defer { try? FileManager.default.removeItem(at: url) }
            let preview = try DelimitedDeckImporter(
                delimiter: delimiter,
                ankiHeaderless: false
            ).load(url)
            XCTAssertEqual(preview.rows.count, expected.count)
            for (row, expected) in zip(preview.rows, expected) {
                XCTAssertEqual(row.values["prompt"], expected.0)
                XCTAssertEqual(row.values["answer"], expected.1)
                XCTAssertEqual(row.values["definition"], expected.2)
            }
        }
    }

    func testDelimitedParserCancellationDuringLargeStream() async throws {
        try requireStressRun()
        let row = "\"prompt with embedded\\nnewline\",\"answer\",\"definition\"\n"
        let data = Data(("prompt,answer,definition\n" + String(repeating: row, count: 100_000)).utf8)
        let url = try temporaryFile(extension: "csv", data: data)
        defer { try? FileManager.default.removeItem(at: url) }
        let task = Task.detached {
            try DelimitedDeckImporter(delimiter: ",", ankiHeaderless: false).load(url)
        }
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("The cancelled parse unexpectedly completed.")
        } catch is CancellationError {
            // Expected at whichever streaming checkpoint observes cancellation.
        } catch {
            XCTFail("Cancellation was reported as \(error).")
        }
    }

    func testHundredThousandCardPreviewAndMappedConversion() throws {
        try requireStressRun()
        let columns = [
            ImportColumn(id: "prompt", name: "prompt"),
            ImportColumn(id: "answer", name: "answer"),
        ]
        let rows = (0..<ImportLimits.maximumCards).map { index in
            ImportedRow(values: ["prompt": "Prompt \(index)", "answer": "Answer \(index)"])
        }
        let preview = ImportPreview(columns: columns, rows: rows, warnings: [])
        try ImportLimits.validatePreview(preview)
        let cards = try ImportNormalization.validatedCards(
            from: preview,
            mapping: .init(prompt: "prompt", answer: "answer", definition: nil, difficulty: nil)
        )
        XCTAssertEqual(cards.count, ImportLimits.maximumCards)
    }

    @MainActor
    func testThreeHundredRoundStateMachineSoak() throws {
        try requireStressRun()
        let rounds = (0..<300).map { index in
            CardSnapshot(
                id: UUID(),
                prompt: "Prompt \(index)",
                answer: "answer",
                definition: "",
                difficulty: index % 8 + 1
            )
        }
        let clock = StressGameClock()
        let session = GameSessionController(
            rounds: rounds,
            configuration: .init(
                levels: Array(1...8),
                questionLayout: .custom,
                customQuestionCount: 300,
                secondsPerQuestion: 300,
                lives: 20,
                skipPolicy: .unlimited
            ),
            clock: clock
        )
        session.start()
        for round in rounds {
            XCTAssertTrue(session.submit("answer", for: round.id).correct)
        }
        XCTAssertTrue(session.isFinished)
        XCTAssertEqual(session.score, 300)
        XCTAssertEqual(session.results.count, 300)
    }

    @MainActor
    func testTwoHundredRandomizedGameModelsPreserveInvariants() throws {
        try requireStressRun()
        let cards = (0..<400).map { index in
            CardSnapshot(
                id: UUID(),
                prompt: "Prompt \(index)",
                answer: "answer \(index)",
                definition: "",
                difficulty: index % 8 + 1
            )
        }
        for seed in 0..<200 {
            let layouts: [QuestionLayout] = [.seven, .ten, .sixteen, .custom]
            let policies: [SkipPolicy] = [.off, .unlimited, .oncePerLevel]
            let layout = layouts[seed % layouts.count]
            let configuration = GameConfiguration(
                levels: Array(1...8),
                questionLayout: layout,
                customQuestionCount: layout == .custom ? 300 : 10,
                secondsPerQuestion: seed.isMultiple(of: 2) ? 3 : 300,
                lives: 20,
                wrongAnswerPenalty: seed.isMultiple(of: 3),
                skipPolicy: policies[seed % policies.count]
            )
            var random = StressSeededGenerator(state: UInt64(seed + 1))
            let rounds = try GameBuilder.makeRounds(
                cards: cards,
                configuration: configuration,
                using: &random
            )
            let clock = StressGameClock()
            let session = GameSessionController(
                rounds: rounds,
                configuration: configuration,
                clock: clock,
                replacementSelector: { $0.first }
            )
            session.start()
            var decision = 0
            while !session.isFinished {
                guard let card = session.currentCard else {
                    return XCTFail("A running session lost its current card.")
                }
                if decision.isMultiple(of: 17) {
                    session.pause()
                    clock.advance(by: 30)
                    session.resume()
                }
                if decision.isMultiple(of: 13), session.canSkip {
                    session.skip()
                } else if decision.isMultiple(of: 11) {
                    _ = session.submit("definitely wrong", for: card.id)
                    if session.pendingRetry != nil { session.continueAfterMiss() }
                    if session.currentCard?.id == card.id {
                        _ = session.submit(card.answer, for: card.id)
                    }
                } else {
                    let token = session.currentRoundToken
                    XCTAssertTrue(session.submit(card.answer, for: token).correct)
                    XCTAssertFalse(session.submit(card.answer, for: token).correct)
                }
                decision += 1
                XCTAssertLessThan(decision, 2_000)
            }
            XCTAssertEqual(
                session.score,
                session.results.filter { $0.status == .correct }.count
            )
            XCTAssertGreaterThanOrEqual(session.lives, 0)
            XCTAssertLessThanOrEqual(session.index, rounds.count)
        }
    }

    @MainActor
    func testHundredThousandCardPersistenceLifecycle() throws {
        try requireStressRun()
        let configuration = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(
            for: Deck.self,
            StudyCard.self,
            configurations: configuration
        )
        let cards = (0..<ImportLimits.maximumCards).map { index in
            StudyCard(prompt: "Prompt \(index)", answer: "Answer \(index)", difficulty: index % 8 + 1)
        }
        let payload = ImportSavePayload(
            name: "Stress",
            filename: "stress.csv",
            source: .csv,
            cards: cards,
            replaceExisting: false
        )
        let deck = try DeckLibraryOperations.save(payload, replacing: nil, in: container.mainContext)
        XCTAssertEqual(deck.cards.count, ImportLimits.maximumCards)
        try DeckLibraryOperations.delete(deck, in: container.mainContext)
        XCTAssertEqual(try container.mainContext.fetchCount(FetchDescriptor<Deck>()), 0)
    }

    private func requireStressRun() throws {
        guard ProcessInfo.processInfo.environment["ANYDEGO_STRESS"] == "1" else {
            throw XCTSkip("Set ANYDEGO_STRESS=1 to run generated large-deck stress tests.")
        }
    }

    private func temporaryFile(extension fileExtension: String, data: Data) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension(fileExtension)
        try data.write(to: url, options: .atomic)
        return url
    }

    private func quotedDelimitedField(_ value: String) -> String {
        "\"\(value.replacingOccurrences(of: "\"", with: "\"\""))\""
    }

    private func fuzzField(
        using generator: inout StressSeededGenerator,
        delimiter: Character
    ) -> String {
        let variants = [
            "plain",
            "comma,value",
            "tab\tvalue",
            "\"quoted\"",
            "embedded\nnewline",
            "embedded\rreturn",
            "日本語カナかな",
            "emoji🧠🎮",
            " leading and trailing ",
            "delimiter\(delimiter)value",
            "",
        ]
        return variants[Int(generator.next() % UInt64(variants.count))]
    }
}

@MainActor
private final class StressGameClock: GameClock {
    var now: TimeInterval = 0

    func advance(by interval: TimeInterval) {
        now += interval
    }

    func scheduleRepeating(
        every interval: TimeInterval,
        action: @escaping @MainActor @Sendable () -> Void
    ) -> any GameTimerToken {
        StressTimerToken()
    }

    private final class StressTimerToken: GameTimerToken {
        func cancel() {}
    }
}

private struct StressSeededGenerator: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return state
    }
}
