import XCTest
@testable import AnyDeGo

final class DelimitedImporterTests: XCTestCase {
    func testQuotedCSVNewlinesAndDuplicateHeaders() throws {
        let url = try temporaryFile(
            extension: "csv",
            data: Data("prompt,answer,Answer\n\"Hello,\nworld\",hello,greeting\n".utf8)
        )
        defer { try? FileManager.default.removeItem(at: url) }
        let preview = try DelimitedDeckImporter(delimiter: ",", ankiHeaderless: false).load(url)
        XCTAssertEqual(preview.columns.map(\.name), ["prompt", "answer", "Answer 2"])
        XCTAssertEqual(preview.rows[0].values["prompt"], "Hello,\nworld")
    }

    func testUTF16TSV() throws {
        let text = "prompt\tanswer\tdefinition\n光\tひかり\tlight\n"
        let url = try temporaryFile(extension: "tsv", data: text.data(using: .utf16LittleEndian, allowLossyConversion: false)!.withLittleEndianBOM)
        defer { try? FileManager.default.removeItem(at: url) }
        let preview = try DelimitedDeckImporter(delimiter: "\t", ankiHeaderless: true).load(url)
        XCTAssertEqual(preview.rows.first?.values["prompt"], "光")
        XCTAssertEqual(preview.rows.first?.values["answer"], "ひかり")
    }

    func testHeaderlessAnkiMetadataDoesNotConsumeFirstCard() throws {
        let text = "#separator:tab\n#html:true\n#columns:Front\tBack\tMeaning\n光\tひかり\tlight\n山\tやま\tmountain\n"
        let url = try temporaryFile(extension: "txt", data: Data(text.utf8))
        defer { try? FileManager.default.removeItem(at: url) }
        let preview = try DelimitedDeckImporter(delimiter: "\t", ankiHeaderless: true).load(url)
        XCTAssertEqual(preview.columns.map(\.name), ["Front", "Back", "Meaning"])
        XCTAssertEqual(preview.rows.count, 2)
        XCTAssertEqual(preview.rows.first?.values["Front"], "光")
    }

    func testAutomaticMappingAndAcceptedAnswerCleanup() {
        let columns = ["Expression", "Reading", "Meaning", "Frequency"].map { ImportColumn(id: $0, name: $0) }
        let mapping = ImportNormalization.guessMapping(columns: columns)
        XCTAssertEqual(mapping.prompt, "Expression")
        XCTAssertEqual(mapping.answer, "Reading")
        XCTAssertEqual(mapping.definition, "Meaning")
        XCTAssertEqual(mapping.difficulty, "Frequency")

        let preview = ImportPreview(
            columns: columns,
            rows: [ImportedRow(values: [
                "Expression": " 学校 ",
                "Reading": "がっこう; ガッコウ ;がっこう",
                "Meaning": "school",
                "Frequency": "1200",
            ])],
            warnings: []
        )
        let card = ImportNormalization.cards(from: preview, mapping: mapping).first
        XCTAssertEqual(card?.prompt, "学校")
        XCTAssertEqual(card?.answer, "がっこう")
        XCTAssertEqual(card?.difficulty, 3)
    }

    func testQualityReportFindsDiscardedDuplicatesAndMissingDefinitions() {
        let columns = ["prompt", "answer", "definition"].map { ImportColumn(id: $0, name: $0) }
        let preview = ImportPreview(
            columns: columns,
            rows: [
                ImportedRow(values: ["prompt": "山", "answer": "やま", "definition": ""]),
                ImportedRow(values: ["prompt": " 山 ", "answer": "さん", "definition": "mountain"]),
                ImportedRow(values: ["prompt": "川", "answer": "", "definition": "river"]),
            ],
            warnings: []
        )
        let analyzed = QualityAnalyzer.analyze(preview)
        XCTAssertEqual(analyzed.warnings.first(where: { $0.kind == .duplicatePrompts })?.count, 1)
        XCTAssertEqual(analyzed.warnings.first(where: { $0.kind == .discardedRows })?.count, 1)
        XCTAssertEqual(analyzed.warnings.first(where: { $0.kind == .missingAnswers })?.count, 1)
        XCTAssertEqual(analyzed.warnings.first(where: { $0.kind == .missingDefinitions })?.count, 1)
    }

    func testKanjiModeFiltersRowsAndNormalizesKatakanaReading() throws {
        let columns = ["front", "back", "meaning"].map { ImportColumn(id: $0, name: $0) }
        let preview = ImportPreview(
            columns: columns,
            rows: [
                ImportedRow(values: ["front": "<b>学校</b>", "back": "ガッコウ [sound:a.mp3]", "meaning": "school"]),
                ImportedRow(values: ["front": "alphabet", "back": "letters", "meaning": ""]),
            ],
            warnings: []
        )
        let normalized = try KanjiDeckNormalizer.normalize(preview)
        XCTAssertEqual(normalized.rows.count, 1)
        XCTAssertEqual(normalized.rows[0].values["prompt"], "学校")
        XCTAssertEqual(normalized.rows[0].values["answer"], "がっこう")
        XCTAssertEqual(normalized.warnings.first(where: { $0.kind == .discardedRows })?.count, 1)
    }

    func testKanjiModeCanAssignAllEightDifficultyLevels() throws {
        let columns = [ImportColumn(id: "prompt", name: "prompt"), ImportColumn(id: "answer", name: "answer")]
        let rows = (1...8).map { count in
            ImportedRow(values: ["prompt": String(repeating: "山", count: count), "answer": String(repeating: "や", count: count)])
        }
        let normalized = try KanjiDeckNormalizer.normalize(.init(columns: columns, rows: rows, warnings: []))
        XCTAssertEqual(Set(normalized.rows.compactMap { $0.values["difficulty"].flatMap(Int.init) }), Set(1...8))
    }

    private func temporaryFile(extension fileExtension: String, data: Data) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension(fileExtension)
        try data.write(to: url, options: .atomic)
        return url
    }
}

private extension Data {
    var withLittleEndianBOM: Data { Data([0xFF, 0xFE]) + self }
}
