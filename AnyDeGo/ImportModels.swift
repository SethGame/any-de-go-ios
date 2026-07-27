import Foundation

enum ImportMode: String, CaseIterable, Identifiable, Sendable { case standard, kanji; var id: String { rawValue } }

struct ImportColumn: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
}

struct ImportedRow: Identifiable, Sendable {
    let id = UUID()
    var values: [String: String]
}

enum ImportWarningKind: String, Sendable {
    case mediaIgnored, discardedRows, missingAnswers, missingDefinitions, duplicatePrompts, suspiciousDefinitions
}

struct ImportWarning: Identifiable, Sendable {
    let id = UUID()
    let kind: ImportWarningKind
    let count: Int
    let message: String
}

struct ImportPreview: Sendable {
    let columns: [ImportColumn]
    var rows: [ImportedRow]
    var warnings: [ImportWarning]
    var worksheetNames: [String] = []
    var selectedWorksheetIndex: Int = 0
}

struct ColumnMapping: Sendable {
    var prompt: ImportColumn.ID
    var answer: ImportColumn.ID
    var definition: ImportColumn.ID?
    var difficulty: ImportColumn.ID?
}

protocol DeckImporter: Sendable {
    func canImport(_ url: URL) -> Bool
    func preview(_ url: URL, mode: ImportMode) async throws -> ImportPreview
}

enum DeckImportError: LocalizedError {
    case unsupportedType
    case unreadable
    case empty
    case limitExceeded(ImportLimitKind)
    case unsupportedSpreadsheet
    case encryptedSpreadsheet
    case malformedPackage
    case unsupportedAnkiVersion
    case noKanjiCards

    var errorDescription: String? {
        switch self {
        case .unsupportedType: String(localized: "Unsupported file type. Choose XLSX, CSV, TSV, TXT, or APKG.")
        case .unreadable: String(localized: "The selected file could not be read.")
        case .empty: String(localized: "No usable rows were found in this file.")
        case let .limitExceeded(kind): limitDescription(kind)
        case .unsupportedSpreadsheet: String(localized: "Legacy XLS and encrypted workbooks are not supported. Export as XLSX or CSV.")
        case .encryptedSpreadsheet: String(localized: "Encrypted spreadsheets are not supported.")
        case .malformedPackage: String(localized: "This Anki package is damaged or uses an unsupported format.")
        case .unsupportedAnkiVersion: String(localized: "This Anki package was created by a newer unsupported version of Anki.")
            case .noKanjiCards: String(localized: "No cards containing both kanji and a kana reading were found.")
        }
    }

    private func limitDescription(_ kind: ImportLimitKind) -> String {
        let value: String.LocalizationValue = switch kind {
        case .sourceFile: "The selected file exceeds the 512 MiB import limit."
        case .collection: "An Anki collection exceeds the 512 MiB expansion limit."
        case .cards: "A deck may contain at most 100,000 cards."
        case .columns: "A file may contain at most 256 columns."
        case .rawCell: "A cell exceeds the 64 KiB import limit."
        case .prompt: "A prompt exceeds the 16 KiB import limit."
        case .answer: "An answer exceeds the 16 KiB import limit."
        case .definition: "A definition exceeds the 64 KiB import limit."
        case .answerAlternatives: "An answer may contain at most 128 alternatives."
        case .legacyModelJSON: "A legacy Anki model exceeds the 8 MiB metadata limit."
        }
        return String(localized: value, table: "LimitErrors")
    }
}

enum ImportNormalization {
    static func normalizedHeader(_ header: String) -> String {
        let trimSet = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{feff}"))
        return header.trimmingCharacters(in: trimSet).lowercased().replacingOccurrences(of: #"[\s_-]+"#, with: "", options: .regularExpression)
    }

    static func uniqueHeaders(_ raw: [String]) -> [String] {
        let trimSet = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{feff}"))
        var counts: [String: Int] = [:]
        var used = Set<String>()
        return raw.enumerated().map { index, item in
            let trimmed = item.trimmingCharacters(in: trimSet)
            let base = trimmed.isEmpty ? "Column \(index + 1)" : trimmed
            let key = normalizedHeader(base)
            counts[key, default: 0] += 1
            var candidate = counts[key] == 1 ? base : "\(base) \(counts[key]!)"
            while used.contains(normalizedHeader(candidate)) {
                counts[key, default: 0] += 1
                candidate = "\(base) \(counts[key]!)"
            }
            used.insert(normalizedHeader(candidate))
            return candidate
        }
    }

    static func guessMapping(columns: [ImportColumn]) -> ColumnMapping {
        func pick(_ names: [String], excluding: Set<String> = []) -> String? {
            columns.first { column in !excluding.contains(column.id) && names.contains(normalizedHeader(column.name)) }?.id
                ?? columns.first { column in !excluding.contains(column.id) && names.contains(where: { normalizedHeader(column.name).contains($0) }) }?.id
        }
        let prompt = pick(["prompt", "front", "question", "term", "kanji", "expression", "word"]) ?? columns.first?.id ?? ""
        let answer = pick(["answer", "back", "reading", "kana", "solution", "translation"], excluding: [prompt])
            ?? columns.first(where: { $0.id != prompt })?.id ?? prompt
        let used = Set([prompt, answer])
        return .init(
            prompt: prompt,
            answer: answer,
            definition: pick(["definition", "meaning", "gloss", "notes", "description"], excluding: used),
            difficulty: pick(["difficulty", "level", "tier", "rank", "frequency", "freq"], excluding: used)
        )
    }

    static func cards(from preview: ImportPreview, mapping: ColumnMapping) -> [StudyCard] {
        (try? validatedCards(from: preview, mapping: mapping)) ?? []
    }

    static func validatedCards(
        from preview: ImportPreview,
        mapping: ColumnMapping
    ) throws -> [StudyCard] {
        var cards: [StudyCard] = []
        cards.reserveCapacity(preview.rows.count)
        for row in preview.rows {
            try Task.checkCancellation()
            let prompt = row.values[mapping.prompt, default: ""].trimmingCharacters(in: .whitespacesAndNewlines)
            let rawAnswer = row.values[mapping.answer, default: ""].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !prompt.isEmpty, !rawAnswer.isEmpty else { continue }
            let definition = mapping.definition.flatMap { row.values[$0] } ?? ""
            try ImportLimits.validateMappedFields(
                prompt: prompt,
                answer: rawAnswer,
                definition: definition
            )
            var seenAnswers = Set<String>()
            let answers = rawAnswer.split(separator: ";").map {
                String($0).trimmingCharacters(in: .whitespacesAndNewlines)
            }.filter { !$0.isEmpty && seenAnswers.insert(AnswerMatcher.normalize($0)).inserted }
            guard !answers.isEmpty else { continue }
            let answer = answers.joined(separator: ";")
            let rawDifficulty = mapping.difficulty.flatMap { row.values[$0] }
            let difficulty = parseDifficulty(rawDifficulty, answer: answer)
            cards.append(
                StudyCard(
                    prompt: prompt,
                    answer: answer,
                    definition: definition,
                    difficulty: difficulty
                )
            )
        }
        guard cards.count <= ImportLimits.maximumCards else {
            throw DeckImportError.limitExceeded(.cards)
        }
        return cards
    }

    static func parseDifficulty(_ raw: String?, answer: String) -> Int {
        if let raw, let number = Int(raw.trimmingCharacters(in: .whitespacesAndNewlines)) {
            if (1...8).contains(number) { return number }
            if number > 8 {
                let upperBounds = [500, 1_000, 2_000, 3_500, 5_000, 7_500, 10_000]
                return (upperBounds.firstIndex(where: { number <= $0 }) ?? 7) + 1
            }
        }
        let length = AnswerMatcher.normalize(answer).replacingOccurrences(of: " ", with: "").count
        return switch length { case ...5: 1; case ...8: 2; case ...12: 3; case ...16: 4; default: 5 }
    }
}
