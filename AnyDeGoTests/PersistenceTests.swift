import SwiftData
import XCTest
@testable import AnyDeGo

@MainActor
final class PersistenceTests: XCTestCase {
    func testStarterDeckSeedingIsIdempotent() throws {
        let container = try makeContainer()
        let context = container.mainContext
        try StarterDecks.seedIfNeeded(in: context)
        try StarterDecks.seedIfNeeded(in: context)
        let decks = try context.fetch(FetchDescriptor<Deck>())
        XCTAssertEqual(decks.count, StarterDecks.all.count)
        XCTAssertTrue(decks.allSatisfy { $0.sourceKind == .builtIn })
    }

    func testCreateRenameDuplicateReplaceAndCascadeDelete() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let originalPayload = ImportSavePayload(
            name: "Imported",
            filename: "deck.csv",
            source: .csv,
            cards: [
                StudyCard(prompt: "one", answer: "1", difficulty: 1),
                StudyCard(prompt: "two", answer: "2", difficulty: 2),
            ],
            replaceExisting: false
        )
        let deck = try DeckLibraryOperations.save(originalPayload, replacing: nil, in: context)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Deck>()), 1)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<StudyCard>()), 2)

        try DeckLibraryOperations.rename(deck, to: " Renamed ", in: context)
        XCTAssertEqual(deck.name, "Renamed")

        let copy = try DeckLibraryOperations.duplicate(deck, in: context)
        XCTAssertEqual(copy.name, "Renamed Copy")
        XCTAssertEqual(copy.cards.count, 2)
        XCTAssertNotEqual(Set(copy.cards.map(\.id)), Set(deck.cards.map(\.id)))

        let replacementPayload = ImportSavePayload(
            name: "Replacement",
            filename: "replacement.xlsx",
            source: .spreadsheet,
            cards: [StudyCard(prompt: "three", answer: "3", difficulty: 8)],
            replaceExisting: true
        )
        try DeckLibraryOperations.save(replacementPayload, replacing: deck, in: context)
        XCTAssertEqual(deck.name, "Replacement")
        XCTAssertEqual(deck.cards.map(\.prompt), ["three"])
        XCTAssertEqual(deck.sourceKind, .spreadsheet)

        let copyCardIDs = Set(copy.cards.map(\.id))
        try DeckLibraryOperations.delete(copy, in: context)
        let remainingCards = try context.fetch(FetchDescriptor<StudyCard>())
        XCTAssertTrue(copyCardIDs.isDisjoint(with: Set(remainingCards.map(\.id))))
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Deck>()), 1)
        XCTAssertEqual(remainingCards.count, 1)
    }

    func testEmptyRenameIsRejected() throws {
        let container = try makeContainer()
        let deck = Deck(name: "Keep", sourceKind: .csv)
        container.mainContext.insert(deck)
        XCTAssertThrowsError(try DeckLibraryOperations.rename(deck, to: "   ", in: container.mainContext))
        XCTAssertEqual(deck.name, "Keep")
    }

    private func makeContainer() throws -> ModelContainer {
        let configuration = ModelConfiguration(isStoredInMemoryOnly: true)
        return try ModelContainer(for: Deck.self, StudyCard.self, configurations: configuration)
    }
}
