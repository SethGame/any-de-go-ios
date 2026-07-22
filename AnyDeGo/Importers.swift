import CoreXLSX
import Foundation

actor ImportService {
    static let shared = ImportService()

    func preview(url: URL, mode: ImportMode, worksheetIndex: Int = 0) async throws -> ImportPreview {
        let didAccess = url.startAccessingSecurityScopedResource()
        defer { if didAccess { url.stopAccessingSecurityScopedResource() } }
        try Task.checkCancellation()
        let ext = url.pathExtension.lowercased()
        let preview: ImportPreview
        switch ext {
        case "csv": preview = try DelimitedDeckImporter(delimiter: ",", ankiHeaderless: false).load(url)
        case "tsv", "txt": preview = try DelimitedDeckImporter(delimiter: "\t", ankiHeaderless: true).load(url)
        case "xlsx": preview = try SpreadsheetDeckImporter(worksheetIndex: worksheetIndex).load(url)
        case "xls": throw DeckImportError.unsupportedSpreadsheet
        case "apkg": preview = try AnkiPackageImporter().load(url)
        default: throw DeckImportError.unsupportedType
        }
        try Task.checkCancellation()
        guard preview.rows.count <= 100_000 else { throw DeckImportError.tooManyCards }
        return mode == .kanji ? try KanjiDeckNormalizer.normalize(preview) : QualityAnalyzer.analyze(preview)
    }
}

struct DelimitedDeckImporter: DeckImporter {
    let delimiter: Character
    let ankiHeaderless: Bool
    func canImport(_ url: URL) -> Bool { ["csv", "tsv", "txt"].contains(url.pathExtension.lowercased()) }
    func preview(_ url: URL, mode: ImportMode) async throws -> ImportPreview { try load(url) }

    func load(_ url: URL) throws -> ImportPreview {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        guard let text = decode(data) else { throw DeckImportError.unreadable }
        let activeDelimiter = declaredDelimiter(in: text) ?? delimiter
        let declaredHeader = declaredColumns(in: text, delimiter: activeDelimiter)
        let matrix = parse(text, delimiter: activeDelimiter)
        guard !matrix.isEmpty else { throw DeckImportError.empty }
        let hasHeader = declaredHeader != nil || !ankiHeaderless || looksLikeHeader(matrix[0])
        let width = matrix.map(\.count).max() ?? 0
        let header = ImportNormalization.uniqueHeaders(declaredHeader ?? (hasHeader ? matrix[0] : (0..<width).map { "Field \($0 + 1)" }))
        let body = hasHeader && declaredHeader == nil ? matrix.dropFirst() : matrix[...]
        let rows = body.filter { $0.contains(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) }.map { values in
            ImportedRow(values: Dictionary(uniqueKeysWithValues: header.enumerated().map { ($0.element, $0.offset < values.count ? values[$0.offset] : "") }))
        }
        guard !rows.isEmpty else { throw DeckImportError.empty }
        return .init(columns: header.map { .init(id: $0, name: $0) }, rows: rows, warnings: [])
    }

    private func decode(_ data: Data) -> String? {
        if data.starts(with: [0xFF, 0xFE]) { return String(data: data, encoding: .utf16LittleEndian) }
        if data.starts(with: [0xFE, 0xFF]) { return String(data: data, encoding: .utf16BigEndian) }
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16)
    }

    private func looksLikeHeader(_ row: [String]) -> Bool {
        let known = Set(["prompt", "answer", "front", "back", "question", "reading", "definition", "difficulty", "expression", "kana"])
        return row.map(ImportNormalization.normalizedHeader).contains { known.contains($0) }
    }

    private func declaredDelimiter(in text: String) -> Character? {
        guard let line = text.split(whereSeparator: { $0.isNewline }).first(where: { $0.lowercased().hasPrefix("#separator:") }) else { return nil }
        let value = line.dropFirst("#separator:".count).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return switch value {
        case "tab", "\\t": "\t"
        case "comma": ","
        case "semicolon": ";"
        case "pipe": "|"
        case "colon": ":"
        case "space": " "
        default: value.count == 1 ? value.first : nil
        }
    }

    private func declaredColumns(in text: String, delimiter: Character) -> [String]? {
        guard let line = text.split(whereSeparator: { $0.isNewline }).first(where: { $0.lowercased().hasPrefix("#columns:") }) else { return nil }
        return line.dropFirst("#columns:".count).split(separator: delimiter, omittingEmptySubsequences: false).map(String.init)
    }

    private func isMetadataDirective(_ row: [String]) -> Bool {
        guard let first = row.first?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else { return false }
        return ["#separator:", "#html:", "#notetype:", "#deck:", "#tags column:", "#guid column:", "#columns:"].contains { first.hasPrefix($0) }
    }

    private func parse(_ text: String, delimiter: Character) -> [[String]] {
        var rows: [[String]] = [], row: [String] = [], cell = "", quoted = false
        let characters = Array(text)
        var i = 0
        while i < characters.count {
            let character = characters[i]
            if character == "\"" {
                if quoted, i + 1 < characters.count, characters[i + 1] == "\"" { cell.append("\""); i += 2; continue }
                quoted.toggle(); i += 1; continue
            }
            if character == delimiter, !quoted { row.append(cell); cell = ""; i += 1; continue }
            if (character == "\n" || character == "\r"), !quoted {
                if character == "\r", i + 1 < characters.count, characters[i + 1] == "\n" { i += 1 }
                row.append(cell); cell = ""
                if row.contains(where: { !$0.isEmpty }), !isMetadataDirective(row) { rows.append(row) }
                row = []; i += 1; continue
            }
            cell.append(character); i += 1
        }
        row.append(cell)
        if row.contains(where: { !$0.isEmpty }), !isMetadataDirective(row) { rows.append(row) }
        return rows
    }
}

struct SpreadsheetDeckImporter: DeckImporter {
    let worksheetIndex: Int
    func canImport(_ url: URL) -> Bool { url.pathExtension.lowercased() == "xlsx" }
    func preview(_ url: URL, mode: ImportMode) async throws -> ImportPreview { try load(url) }

    func load(_ url: URL) throws -> ImportPreview {
        let signature = try Data(contentsOf: url, options: .mappedIfSafe).prefix(8)
        if Array(signature) == [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1] {
            throw DeckImportError.encryptedSpreadsheet
        }
        guard let file = XLSXFile(filepath: url.path) else { throw DeckImportError.unsupportedSpreadsheet }
        do {
            let namedPaths = try file.parseWorkbooks().flatMap { try file.parseWorksheetPathsAndNames(workbook: $0) }
            let paths = namedPaths.isEmpty ? try file.parseWorksheetPaths() : namedPaths.map(\.path)
            guard !paths.isEmpty else { throw DeckImportError.empty }
            let index = min(max(worksheetIndex, 0), paths.count - 1)
            let worksheet = try file.parseWorksheet(at: paths[index])
            let sharedStrings = try file.parseSharedStrings()
            let positionedRows = (worksheet.data?.rows ?? []).map { row in
                Dictionary(uniqueKeysWithValues: row.cells.map { cell in
                    let value: String
                    if let sharedStrings {
                        value = cell.stringValue(sharedStrings) ?? cell.inlineString?.text ?? cell.value ?? ""
                    } else {
                        value = cell.inlineString?.text ?? cell.value ?? ""
                    }
                    return (columnIndex(cell.reference.column.value), value)
                })
            }
            let width = (positionedRows.flatMap { $0.keys }.max() ?? -1) + 1
            let matrix = positionedRows.map { row in
                (0..<width).map { row[$0] ?? "" }
            }
            guard matrix.count > 1 else { throw DeckImportError.empty }
            let headers = ImportNormalization.uniqueHeaders(matrix[0])
            let rows = matrix.dropFirst().map { values in
                ImportedRow(values: Dictionary(uniqueKeysWithValues: headers.enumerated().map { ($0.element, $0.offset < values.count ? values[$0.offset] : "") }))
            }
            return .init(
                columns: headers.map { .init(id: $0, name: $0) }, rows: rows, warnings: [],
                worksheetNames: paths.indices.map { namedPaths.indices.contains($0) ? (namedPaths[$0].name ?? "Sheet \($0 + 1)") : "Sheet \($0 + 1)" }, selectedWorksheetIndex: index
            )
        } catch let error as DeckImportError { throw error }
        catch { throw DeckImportError.unsupportedSpreadsheet }
    }

    private func columnIndex(_ reference: String) -> Int {
        reference.uppercased().unicodeScalars.reduce(0) { partial, scalar in
            partial * 26 + Int(scalar.value - 65 + 1)
        } - 1
    }
}

enum QualityAnalyzer {
    static func analyze(_ preview: ImportPreview) -> ImportPreview {
        var result = preview
        result.warnings.removeAll {
            [.discardedRows, .missingAnswers, .missingDefinitions, .duplicatePrompts, .suspiciousDefinitions].contains($0.kind)
        }
        let mapping = ImportNormalization.guessMapping(columns: preview.columns)
        var prompts = Set<String>(), duplicates = 0, discarded = 0, missingAnswers = 0, missingDefinitions = 0, suspicious = 0
        for row in preview.rows {
            let prompt = row.values[mapping.prompt, default: ""].trimmingCharacters(in: .whitespacesAndNewlines)
            let answer = row.values[mapping.answer, default: ""].trimmingCharacters(in: .whitespacesAndNewlines)
            if prompt.isEmpty || answer.isEmpty { discarded += 1 }
            if !prompt.isEmpty && answer.isEmpty { missingAnswers += 1 }
            let key = AnswerMatcher.normalize(prompt)
            if !key.isEmpty && !prompts.insert(key).inserted { duplicates += 1 }
            let definition = mapping.definition.flatMap { row.values[$0] }?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if definition.isEmpty { missingDefinitions += 1 }
            if definition.count > 1_000 { suspicious += 1 }
        }
        if discarded > 0 { result.warnings.append(.init(kind: .discardedRows, count: discarded, message: String(localized: "\(discarded) rows with a blank prompt or answer will be discarded."))) }
        if duplicates > 0 { result.warnings.append(.init(kind: .duplicatePrompts, count: duplicates, message: String(localized: "\(duplicates) duplicate prompts found."))) }
        if missingAnswers > 0 { result.warnings.append(.init(kind: .missingAnswers, count: missingAnswers, message: String(localized: "\(missingAnswers) rows have no answer."))) }
        if missingDefinitions > 0 { result.warnings.append(.init(kind: .missingDefinitions, count: missingDefinitions, message: String(localized: "\(missingDefinitions) rows have no definition."))) }
        if suspicious > 0 { result.warnings.append(.init(kind: .suspiciousDefinitions, count: suspicious, message: String(localized: "\(suspicious) unusually long definitions found."))) }
        return result
    }
}

enum KanjiDeckNormalizer {
    static func normalize(_ preview: ImportPreview) throws -> ImportPreview {
        let columns = preview.columns
        let mapping = ImportNormalization.guessMapping(columns: columns)
        var normalized: [ImportedRow] = [], discarded = 0
        for row in preview.rows {
            let preferred = row.values[mapping.prompt, default: ""]
            let prompt = ([preferred] + columns.compactMap { row.values[$0.id] }).map(cleanPrompt).first(where: containsKanji) ?? ""
            let candidates = columns.compactMap { row.values[$0.id] }
            let reading = candidates.lazy.map(extractKana).first(where: { !$0.isEmpty }) ?? ""
            guard !prompt.isEmpty, !reading.isEmpty else { discarded += 1; continue }
            let definition = mapping.definition.flatMap { row.values[$0] }.map(cleanText) ?? ""
            normalized.append(.init(values: ["prompt": prompt, "answer": reading, "definition": definition, "difficulty": ""]))
        }
        guard !normalized.isEmpty else { throw DeckImportError.noKanjiCards }
        let sorted = normalized.sorted { complexity($0) < complexity($1) }
        let rows = sorted.enumerated().map { index, row -> ImportedRow in
            var copy = row
            copy.values["difficulty"] = String(min(8, 1 + (index * 8 / max(sorted.count, 1))))
            return copy
        }
        var result = QualityAnalyzer.analyze(.init(
            columns: ["prompt", "answer", "definition", "difficulty"].map { .init(id: $0, name: $0) },
            rows: rows,
            warnings: preview.warnings
        ))
        if discarded > 0 {
            result.warnings.append(.init(
                kind: .discardedRows,
                count: discarded,
                message: String(localized: "\(discarded) rows without a kanji prompt and kana reading were discarded.")
            ))
        }
        return result
    }

    static func cleanText(_ value: String) -> String {
        value.replacingOccurrences(of: #"<br\s*/?>"#, with: "; ", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: #"<[^>]+>"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\[sound:[^\]]+\]"#, with: " ", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: "&nbsp;", with: " ").replacingOccurrences(of: "&amp;", with: "&")
            .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    static func cleanPrompt(_ value: String) -> String {
        let withoutAnnotations = value.replacingOccurrences(of: #"<rt\b[^>]*>[\s\S]*?</rt>"#, with: "", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: #"\[[ぁ-ゖァ-ヺー\s]+\]"#, with: "", options: .regularExpression)
        return cleanText(withoutAnnotations)
    }

    static func containsKanji(_ value: String) -> Bool {
        value.unicodeScalars.contains { scalar in
            switch scalar.value {
            case 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF:
                true
            default:
                false
            }
        }
    }
    static func extractKana(_ value: String) -> String {
        let cleaned = AnswerMatcher.normalize(cleanText(value))
        var parts: [String] = [], current = ""
        for scalar in cleaned.unicodeScalars {
            if (0x3041...0x3096).contains(scalar.value) || scalar.value == 0x30FC {
                current.unicodeScalars.append(scalar)
            } else if !current.isEmpty {
                parts.append(current); current = ""
            }
        }
        if !current.isEmpty { parts.append(current) }
        return parts.uniqued().joined(separator: ";")
    }
    private static func complexity(_ row: ImportedRow) -> Int { row.values["prompt", default: ""].count * 2 + row.values["answer", default: ""].count }
}

private extension Sequence where Element: Hashable {
    func uniqued() -> [Element] { var seen = Set<Element>(); return filter { seen.insert($0).inserted } }
}
