import Foundation
import SwiftData

enum DeckLibraryError: LocalizedError {
    case emptyName

    var errorDescription: String? {
        switch self {
        case .emptyName: String(localized: "Deck names cannot be empty.")
        }
    }
}

@MainActor
enum DeckLibraryOperations {
    static func rename(_ deck: Deck, to proposedName: String, in context: ModelContext) throws {
        let name = proposedName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw DeckLibraryError.emptyName }
        deck.name = name
        deck.updatedAt = .now
        try context.save()
    }

    @discardableResult
    static func duplicate(_ deck: Deck, in context: ModelContext) throws -> Deck {
        let cards = deck.cards.map {
            StudyCard(prompt: $0.prompt, answer: $0.answer, definition: $0.definition, difficulty: $0.difficulty)
        }
        let copy = Deck(
            name: "\(deck.name) Copy",
            sourceKind: deck.sourceKind,
            sourceFilename: deck.sourceFilename,
            cards: cards
        )
        context.insert(copy)
        try context.save()
        return copy
    }

    @discardableResult
    static func save(_ payload: ImportSavePayload, replacing deck: Deck?, in context: ModelContext) throws -> Deck {
        let name = payload.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw DeckLibraryError.emptyName }
        if let deck {
            deck.name = name
            deck.sourceKind = payload.source
            deck.sourceFilename = payload.filename
            deck.cards.forEach(context.delete)
            deck.cards = payload.cards
            deck.updatedAt = .now
            try context.save()
            return deck
        }
        let deck = Deck(name: name, sourceKind: payload.source, sourceFilename: payload.filename, cards: payload.cards)
        context.insert(deck)
        try context.save()
        return deck
    }

    static func delete(_ deck: Deck, in context: ModelContext) throws {
        context.delete(deck)
        try context.save()
    }
}
