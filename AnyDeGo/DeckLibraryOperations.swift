import Foundation
import SwiftData

enum DeckLibraryError: LocalizedError {
    case emptyName
    case missingDeck

    var errorDescription: String? {
        switch self {
        case .emptyName: String(localized: "Deck names cannot be empty.")
        case .missingDeck:
            String(localized: "The deck is no longer available.", table: "AppStrings")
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
    static func save(
        _ payload: ImportSavePayload,
        replacing deck: Deck?,
        in context: ModelContext,
        beforeCommit: () throws -> Void = {}
    ) throws -> Deck {
        let name = payload.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw DeckLibraryError.emptyName }
        guard payload.cards.count <= ImportLimits.maximumCards else {
            throw DeckImportError.limitExceeded(.cards)
        }
        for card in payload.cards {
            try ImportLimits.validateMappedFields(
                prompt: card.prompt,
                answer: card.answer,
                definition: card.definition
            )
        }

        if let deck {
            let deckID = deck.id
            let replacementContext = ModelContext(context.container)
            replacementContext.autosaveEnabled = false
            let descriptor = FetchDescriptor<Deck>(
                predicate: #Predicate { candidate in candidate.id == deckID }
            )
            guard let persistedDeck = try replacementContext.fetch(descriptor).first else {
                throw DeckLibraryError.missingDeck
            }
            let replacementCards = payload.cards.map {
                StudyCard(
                    id: $0.id,
                    prompt: $0.prompt,
                    answer: $0.answer,
                    definition: $0.definition,
                    difficulty: $0.difficulty
                )
            }
            let replacement = Deck(
                id: deckID,
                name: name,
                sourceKind: payload.source,
                sourceFilename: payload.filename,
                importedAt: persistedDeck.importedAt,
                updatedAt: .now,
                cards: replacementCards
            )
            try replacementContext.transaction {
                // Replace the aggregate instead of mutating its registered
                // objects in place. On iOS 17, failed SwiftData transactions can
                // retain attempted property values in the identity map even
                // though the store rolled back. An isolated context keeps that
                // failed identity map out of the live library UI.
                replacementContext.delete(persistedDeck)
                replacementContext.insert(replacement)
                try beforeCommit()
                try replacementContext.save()
            }
            return replacement
        }

        var savedDeck: Deck?
        try context.transaction {
            let created = Deck(
                name: name,
                sourceKind: payload.source,
                sourceFilename: payload.filename,
                cards: payload.cards
            )
            context.insert(created)
            try beforeCommit()
            try context.save()
            savedDeck = created
        }
        guard let savedDeck else { throw DeckLibraryError.emptyName }
        return savedDeck
    }

    static func delete(_ deck: Deck, in context: ModelContext) throws {
        context.delete(deck)
        try context.save()
    }
}
