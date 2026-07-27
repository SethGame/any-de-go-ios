import Foundation

enum ImportLimitKind: String, Sendable {
    case sourceFile
    case collection
    case cards
    case columns
    case rawCell
    case prompt
    case answer
    case definition
    case answerAlternatives
    case legacyModelJSON
}

enum ImportLimits {
    static let maximumCards = 100_000
    static let maximumSourceBytes = 512 * 1_024 * 1_024
    static let maximumCollectionBytes = 512 * 1_024 * 1_024
    static let maximumColumns = 256
    static let maximumRawCellBytes = 64 * 1_024
    static let maximumPromptBytes = 16 * 1_024
    static let maximumAnswerBytes = 16 * 1_024
    static let maximumDefinitionBytes = 64 * 1_024
    static let maximumAnswerAlternatives = 128
    static let maximumLegacyModelJSONBytes = 8 * 1_024 * 1_024

    static func validateSource(_ url: URL) throws {
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard values.isRegularFile == true else { throw DeckImportError.unreadable }
        if let size = values.fileSize, size > maximumSourceBytes {
            throw DeckImportError.limitExceeded(.sourceFile)
        }
    }

    static func validatePreview(_ preview: ImportPreview) throws {
        guard preview.columns.count <= maximumColumns else {
            throw DeckImportError.limitExceeded(.columns)
        }
        guard preview.rows.count <= maximumCards else {
            throw DeckImportError.limitExceeded(.cards)
        }
        for row in preview.rows {
            try Task.checkCancellation()
            if row.values.values.contains(where: { $0.utf8.count > maximumRawCellBytes }) {
                throw DeckImportError.limitExceeded(.rawCell)
            }
        }
    }

    static func validateMappedFields(prompt: String, answer: String, definition: String) throws {
        guard prompt.utf8.count <= maximumPromptBytes else {
            throw DeckImportError.limitExceeded(.prompt)
        }
        guard answer.utf8.count <= maximumAnswerBytes else {
            throw DeckImportError.limitExceeded(.answer)
        }
        guard definition.utf8.count <= maximumDefinitionBytes else {
            throw DeckImportError.limitExceeded(.definition)
        }
        let alternativeCount = answer.split(separator: ";", omittingEmptySubsequences: false).count
        guard alternativeCount <= maximumAnswerAlternatives else {
            throw DeckImportError.limitExceeded(.answerAlternatives)
        }
    }
}
