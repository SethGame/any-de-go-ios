import Foundation
import SwiftData

enum DeckSourceKind: String, Codable, CaseIterable, Sendable {
    case builtIn, csv, spreadsheet, ankiText, ankiPackage
}

@Model
final class Deck {
    @Attribute(.unique) var id: UUID
    var name: String
    var sourceKindRaw: String
    var sourceFilename: String
    var importedAt: Date
    var updatedAt: Date
    @Relationship(deleteRule: .cascade) var cards: [StudyCard]

    init(
        id: UUID = UUID(),
        name: String,
        sourceKind: DeckSourceKind,
        sourceFilename: String = "",
        importedAt: Date = .now,
        updatedAt: Date = .now,
        cards: [StudyCard] = []
    ) {
        self.id = id
        self.name = name
        self.sourceKindRaw = sourceKind.rawValue
        self.sourceFilename = sourceFilename
        self.importedAt = importedAt
        self.updatedAt = updatedAt
        self.cards = cards
    }

    var sourceKind: DeckSourceKind {
        get { DeckSourceKind(rawValue: sourceKindRaw) ?? .csv }
        set { sourceKindRaw = newValue.rawValue }
    }

    var snapshots: [CardSnapshot] {
        cards.map { CardSnapshot(id: $0.id, prompt: $0.prompt, answer: $0.answer, definition: $0.definition, difficulty: $0.difficulty) }
    }
}

@Model
final class StudyCard {
    @Attribute(.unique) var id: UUID
    var prompt: String
    var answer: String
    var definition: String
    var difficulty: Int

    init(id: UUID = UUID(), prompt: String, answer: String, definition: String = "", difficulty: Int = 1) {
        self.id = id
        self.prompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        self.answer = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        self.definition = definition.trimmingCharacters(in: .whitespacesAndNewlines)
        self.difficulty = min(max(difficulty, 1), 8)
    }
}

struct CardSnapshot: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    let prompt: String
    let answer: String
    let definition: String
    let difficulty: Int
}

enum StarterDecks {
    static let all: [(String, [(String, String, String, Int)])] = [
        ("Japanese Starter", [
            ("日", "ひ;にち;じつ", "Day or sun.", 1),
            ("木", "き;もく;ぼく", "Tree or wood.", 1),
            ("山", "やま;さん", "Mountain.", 1),
            ("川", "かわ;せん", "River.", 1),
            ("勉強", "べんきょう", "Study or learning.", 2),
            ("図書館", "としょかん", "Library.", 3),
            ("環境", "かんきょう", "Environment.", 4),
            ("曖昧", "あいまい", "Vague or ambiguous.", 5),
        ]),
        ("Biology Basics", [
            ("Powerhouse of the cell", "mitochondria", "Organelle that produces ATP.", 1),
            ("Basic unit of heredity", "gene", "A DNA segment contributing to a trait.", 1),
            ("Movement of water across a membrane", "osmosis", "Movement through a semipermeable membrane.", 2),
            ("Process plants use to convert light into energy", "photosynthesis", "Produces stored chemical energy.", 3),
        ]),
        ("General Concepts", [
            ("A comparison using like or as", "simile", "A figure of speech.", 1),
            ("Government by the people", "democracy", "Direct or representative government.", 2),
            ("Change in velocity over time", "acceleration", "A vector quantity.", 3),
            ("Study of knowledge", "epistemology", "A branch of philosophy.", 4),
        ]),
    ]

    @MainActor
    static func seedIfNeeded(in context: ModelContext) throws {
        guard try context.fetch(FetchDescriptor<Deck>()).contains(where: { $0.sourceKind == .builtIn }) == false else { return }
        for (name, rows) in all {
            let cards = rows.map { StudyCard(prompt: $0.0, answer: $0.1, definition: $0.2, difficulty: $0.3) }
            context.insert(Deck(name: name, sourceKind: .builtIn, cards: cards))
        }
        try context.save()
    }
}
