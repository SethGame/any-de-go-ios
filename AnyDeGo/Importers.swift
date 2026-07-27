import CoreXLSX
import Foundation

actor ImportService {
    static let shared = ImportService()

    func preview(url: URL, mode: ImportMode, worksheetIndex: Int = 0) async throws -> ImportPreview {
        let didAccess = url.startAccessingSecurityScopedResource()
        defer { if didAccess { url.stopAccessingSecurityScopedResource() } }
        try Task.checkCancellation()
        try ImportLimits.validateSource(url)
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
        try ImportLimits.validatePreview(preview)
        return mode == .kanji ? try KanjiDeckNormalizer.normalize(preview) : QualityAnalyzer.analyze(preview)
    }
}

struct DelimitedDeckImporter: DeckImporter {
    let delimiter: Character
    let ankiHeaderless: Bool
    func canImport(_ url: URL) -> Bool { ["csv", "tsv", "txt"].contains(url.pathExtension.lowercased()) }
    func preview(_ url: URL, mode: ImportMode) async throws -> ImportPreview { try load(url) }

    func load(_ url: URL) throws -> ImportPreview {
        try ImportLimits.validateSource(url)
        let prefixHandle = try FileHandle(forReadingFrom: url)
        let prefix = try prefixHandle.read(upToCount: 64 * 1_024) ?? Data()
        try prefixHandle.close()
        let littleEndianUTF16 = prefix.starts(with: [0xFF, 0xFE])
        let bigEndianUTF16 = prefix.starts(with: [0xFE, 0xFF])
        let utf16 = littleEndianUTF16 || bigEndianUTF16
        let metadataText: String
        let matrix: [[String]]
        let activeDelimiter: Character
        let declaredHeader: [String]?
        if utf16 {
            guard let text = decode(prefix) else { throw DeckImportError.unreadable }
            metadataText = text
            activeDelimiter = declaredDelimiter(in: text) ?? delimiter
            declaredHeader = declaredColumns(in: text, delimiter: activeDelimiter)
            matrix = try parseUTF16File(
                url,
                littleEndian: littleEndianUTF16,
                delimiter: activeDelimiter
            )
        } else {
            let text = String(decoding: prefix, as: UTF8.self)
            metadataText = text
            activeDelimiter = declaredDelimiter(in: text) ?? delimiter
            declaredHeader = declaredColumns(in: text, delimiter: activeDelimiter)
            matrix = try parseUTF8File(url, delimiter: activeDelimiter)
        }
        _ = metadataText
        guard !matrix.isEmpty else { throw DeckImportError.empty }
        let hasHeader = declaredHeader != nil || !ankiHeaderless || looksLikeHeader(matrix[0])
        let width = matrix.map(\.count).max() ?? 0
        guard width <= ImportLimits.maximumColumns else {
            throw DeckImportError.limitExceeded(.columns)
        }
        let header = ImportNormalization.uniqueHeaders(declaredHeader ?? (hasHeader ? matrix[0] : (0..<width).map { "Field \($0 + 1)" }))
        let body = hasHeader && declaredHeader == nil ? matrix.dropFirst() : matrix[...]
        let rows = body.filter { $0.contains(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) }.map { values in
            ImportedRow(values: Dictionary(uniqueKeysWithValues: header.enumerated().map { ($0.element, $0.offset < values.count ? values[$0.offset] : "") }))
        }
        guard !rows.isEmpty else { throw DeckImportError.empty }
        return .init(columns: header.map { .init(id: $0, name: $0) }, rows: rows, warnings: [])
    }

    private func decode(_ data: Data) -> String? {
        if data.starts(with: [0xFF, 0xFE]) {
            return decodeCompleteUTF16Prefix(data, littleEndian: true)
        }
        if data.starts(with: [0xFE, 0xFF]) {
            return decodeCompleteUTF16Prefix(data, littleEndian: false)
        }
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16)
    }

    private func decodeCompleteUTF16Prefix(_ data: Data, littleEndian: Bool) -> String? {
        var complete = Data(data.prefix(data.count - data.count % 2))
        if complete.count >= 4 {
            let penultimate = complete.index(complete.endIndex, offsetBy: -2)
            let final = complete.index(after: penultimate)
            let first = UInt16(complete[penultimate])
            let second = UInt16(complete[final])
            let finalUnit = littleEndian ? first | second << 8 : first << 8 | second
            if (0xD800...0xDBFF).contains(finalUnit) {
                complete.removeLast(2)
            }
        }
        return String(
            data: complete,
            encoding: littleEndian ? .utf16LittleEndian : .utf16BigEndian
        )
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

    private func parse(_ text: String, delimiter: Character) throws -> [[String]] {
        var parser = DelimitedCharacterParser(delimiter: delimiter)
        try parser.consume(text)
        return try parser.finish()
    }

    private func parseUTF16File(
        _ url: URL,
        littleEndian: Bool,
        delimiter: Character
    ) throws -> [[String]] {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        try handle.seek(toOffset: 2)
        let encoding: String.Encoding = littleEndian ? .utf16LittleEndian : .utf16BigEndian
        var pending = Data()
        var parser = DelimitedCharacterParser(delimiter: delimiter)

        while let chunk = try handle.read(upToCount: 64 * 1_024), !chunk.isEmpty {
            try Task.checkCancellation()
            pending.append(chunk)
            var processCount = pending.count - pending.count % 2
            if processCount >= 2 {
                let penultimateIndex = pending.index(pending.startIndex, offsetBy: processCount - 2)
                let finalIndex = pending.index(after: penultimateIndex)
                let first = UInt16(pending[penultimateIndex])
                let second = UInt16(pending[finalIndex])
                let finalUnit = littleEndian ? first | second << 8 : first << 8 | second
                if (0xD800...0xDBFF).contains(finalUnit) {
                    processCount -= 2
                }
            }
            guard processCount > 0 else { continue }
            let segment = pending.prefix(processCount)
            guard let text = String(data: segment, encoding: encoding) else {
                throw DeckImportError.unreadable
            }
            try parser.consume(text)
            pending = Data(pending.dropFirst(processCount))
        }
        guard pending.isEmpty else { throw DeckImportError.unreadable }
        return try parser.finish()
    }

    private func parseUTF8File(_ url: URL, delimiter: Character) throws -> [[String]] {
        guard let delimiterByte = String(delimiter).utf8.first,
              String(delimiter).utf8.count == 1
        else { throw DeckImportError.unreadable }

        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var rows: [[String]] = []
        var row: [String] = []
        var cell = Data()
        var quoted = false
        var previousWasQuote = false
        var skipLineFeed = false
        var firstCell = true

        func finishCell() throws {
            guard cell.count <= ImportLimits.maximumRawCellBytes else {
                throw DeckImportError.limitExceeded(.rawCell)
            }
            guard var value = String(data: cell, encoding: .utf8) else {
                throw DeckImportError.unreadable
            }
            if firstCell {
                value.removePrefix("\u{feff}")
                firstCell = false
            }
            row.append(value)
            cell.removeAll(keepingCapacity: true)
            guard row.count <= ImportLimits.maximumColumns else {
                throw DeckImportError.limitExceeded(.columns)
            }
        }
        func finishRow() throws {
            try finishCell()
            if row.contains(where: { !$0.isEmpty }), !isMetadataDirective(row) {
                rows.append(row)
                guard rows.count <= ImportLimits.maximumCards + 1 else {
                    throw DeckImportError.limitExceeded(.cards)
                }
            }
            row = []
        }
        func append(_ byte: UInt8) throws {
            if byte == 0 { throw DeckImportError.unreadable }
            cell.append(byte)
            guard cell.count <= ImportLimits.maximumRawCellBytes else {
                throw DeckImportError.limitExceeded(.rawCell)
            }
        }

        while let chunk = try handle.read(upToCount: 64 * 1_024), !chunk.isEmpty {
            try Task.checkCancellation()
            for byte in chunk {
                if skipLineFeed {
                    skipLineFeed = false
                    if byte == 0x0A { continue }
                }
                if byte == 0x22 {
                    if quoted, previousWasQuote {
                        try append(byte)
                        previousWasQuote = false
                    } else if quoted {
                        previousWasQuote = true
                    } else {
                        quoted = true
                    }
                    continue
                }
                if previousWasQuote {
                    quoted = false
                    previousWasQuote = false
                }
                if byte == delimiterByte, !quoted {
                    try finishCell()
                    continue
                }
                if (byte == 0x0A || byte == 0x0D), !quoted {
                    try finishRow()
                    skipLineFeed = byte == 0x0D
                    continue
                }
                try append(byte)
            }
        }
        if previousWasQuote { quoted = false }
        guard !quoted else { throw DeckImportError.unreadable }
        if !cell.isEmpty || !row.isEmpty { try finishRow() }
        return rows
    }
}

private struct DelimitedCharacterParser {
    let delimiter: Character
    private(set) var rows: [[String]] = []
    private var row: [String] = []
    private var cell = ""
    private var cellUTF8Bytes = 0
    private var quoted = false
    private var previousWasQuote = false
    private var skipLineFeed = false

    init(delimiter: Character) {
        self.delimiter = delimiter
    }

    mutating func consume(_ text: String) throws {
        for character in text {
            try Task.checkCancellation()
            if character == "\0" { throw DeckImportError.unreadable }
            if skipLineFeed {
                skipLineFeed = false
                if character == "\n" { continue }
            }
            if character == "\"" {
                if quoted, previousWasQuote {
                    try append("\"")
                    previousWasQuote = false
                } else if quoted {
                    previousWasQuote = true
                } else {
                    quoted = true
                }
                continue
            }
            if previousWasQuote {
                quoted = false
                previousWasQuote = false
            }
            if character == delimiter, !quoted {
                try finishCell()
                continue
            }
            if (character == "\n" || character == "\r"), !quoted {
                try finishRow()
                skipLineFeed = character == "\r"
                continue
            }
            try append(character)
        }
    }

    mutating func finish() throws -> [[String]] {
        if previousWasQuote {
            quoted = false
            previousWasQuote = false
        }
        guard !quoted else { throw DeckImportError.unreadable }
        if !cell.isEmpty || !row.isEmpty { try finishRow() }
        return rows
    }

    private mutating func append(_ character: Character) throws {
        cellUTF8Bytes += String(character).utf8.count
        guard cellUTF8Bytes <= ImportLimits.maximumRawCellBytes else {
            throw DeckImportError.limitExceeded(.rawCell)
        }
        cell.append(character)
    }

    private mutating func finishCell() throws {
        row.append(cell)
        cell = ""
        cellUTF8Bytes = 0
        guard row.count <= ImportLimits.maximumColumns else {
            throw DeckImportError.limitExceeded(.columns)
        }
    }

    private mutating func finishRow() throws {
        try finishCell()
        if row.contains(where: { !$0.isEmpty }), !isMetadataDirective(row) {
            rows.append(row)
            guard rows.count <= ImportLimits.maximumCards + 1 else {
                throw DeckImportError.limitExceeded(.cards)
            }
        }
        row = []
    }

    private func isMetadataDirective(_ row: [String]) -> Bool {
        guard let first = row.first?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        else { return false }
        return [
            "#separator:", "#html:", "#notetype:", "#deck:",
            "#tags column:", "#guid column:", "#columns:",
        ].contains { first.hasPrefix($0) }
    }
}

private extension String {
    mutating func removePrefix(_ prefix: String) {
        guard hasPrefix(prefix) else { return }
        removeFirst(prefix.count)
    }
}

struct SpreadsheetDeckImporter: DeckImporter {
    let worksheetIndex: Int
    func canImport(_ url: URL) -> Bool { url.pathExtension.lowercased() == "xlsx" }
    func preview(_ url: URL, mode: ImportMode) async throws -> ImportPreview { try load(url) }

    func load(_ url: URL) throws -> ImportPreview {
        try ImportLimits.validateSource(url)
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
            let worksheetRows = worksheet.data?.rows ?? []
            guard worksheetRows.count <= ImportLimits.maximumCards + 1 else {
                throw DeckImportError.limitExceeded(.cards)
            }
            var positionedRows: [[Int: String]] = []
            positionedRows.reserveCapacity(worksheetRows.count)
            for row in worksheetRows {
                try Task.checkCancellation()
                var positioned: [Int: String] = [:]
                for cell in row.cells {
                    let value: String
                    if let sharedStrings {
                        value = cell.stringValue(sharedStrings) ?? cell.inlineString?.text ?? cell.value ?? ""
                    } else {
                        value = cell.inlineString?.text ?? cell.value ?? ""
                    }
                    guard value.utf8.count <= ImportLimits.maximumRawCellBytes else {
                        throw DeckImportError.limitExceeded(.rawCell)
                    }
                    let column = columnIndex(cell.reference.column.value)
                    guard column < ImportLimits.maximumColumns else {
                        throw DeckImportError.limitExceeded(.columns)
                    }
                    positioned[column] = value
                }
                positionedRows.append(positioned)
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
