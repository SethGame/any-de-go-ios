import XCTest
import ZIPFoundation
@testable import AnyDeGo

final class LimitEdgeCaseTests: XCTestCase {
    func testSourceFileBoundaryUsesSparseFilesWithoutAllocatingPayload() throws {
        for size in [
            0,
            1,
            ImportLimits.maximumSourceBytes - 1,
            ImportLimits.maximumSourceBytes,
        ] {
            let valid = try temporaryFile(extension: "csv", data: Data())
            defer { try? FileManager.default.removeItem(at: valid) }
            let handle = try FileHandle(forWritingTo: valid)
            try handle.truncate(atOffset: UInt64(size))
            try handle.close()
            XCTAssertNoThrow(try ImportLimits.validateSource(valid), "size \(size)")
        }

        let oversized = try temporaryFile(extension: "csv", data: Data())
        defer { try? FileManager.default.removeItem(at: oversized) }
        let handle = try FileHandle(forWritingTo: oversized)
        try handle.truncate(atOffset: UInt64(ImportLimits.maximumSourceBytes + 1))
        try handle.close()
        XCTAssertThrowsError(try ImportLimits.validateSource(oversized)) { error in
            guard case DeckImportError.limitExceeded(.sourceFile) = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
        XCTAssertThrowsError(
            try DelimitedDeckImporter(delimiter: ",", ankiHeaderless: false).load(oversized)
        ) { error in
            guard case DeckImportError.limitExceeded(.sourceFile) = error else {
                return XCTFail("Direct importer bypassed source limit: \(error)")
            }
        }
    }

    func testDelimitedColumnBoundaries() throws {
        let importer = DelimitedDeckImporter(delimiter: ",", ankiHeaderless: false)
        let validHeaders = (0..<ImportLimits.maximumColumns).map { "column\($0)" }.joined(separator: ",")
        let validValues = Array(repeating: "x", count: ImportLimits.maximumColumns).joined(separator: ",")
        let valid = try temporaryFile(extension: "csv", data: Data("\(validHeaders)\n\(validValues)\n".utf8))
        defer { try? FileManager.default.removeItem(at: valid) }
        XCTAssertEqual(try importer.load(valid).columns.count, ImportLimits.maximumColumns)

        let invalidHeaders = (0...ImportLimits.maximumColumns).map { "column\($0)" }.joined(separator: ",")
        let invalid = try temporaryFile(extension: "csv", data: Data("\(invalidHeaders)\nx\n".utf8))
        defer { try? FileManager.default.removeItem(at: invalid) }
        XCTAssertThrowsError(try importer.load(invalid)) { error in
            guard case DeckImportError.limitExceeded(.columns) = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testDelimitedCellBoundaryAndMalformedInput() throws {
        let importer = DelimitedDeckImporter(delimiter: ",", ankiHeaderless: false)
        let exactCell = String(repeating: "a", count: ImportLimits.maximumRawCellBytes)
        let valid = try temporaryFile(
            extension: "csv",
            data: Data("prompt,answer\n\"\(exactCell)\",ok\n".utf8)
        )
        defer { try? FileManager.default.removeItem(at: valid) }
        XCTAssertEqual(try importer.load(valid).rows[0].values["prompt"]?.utf8.count, ImportLimits.maximumRawCellBytes)

        let oversized = try temporaryFile(
            extension: "csv",
            data: Data("prompt,answer\n\(exactCell)a,ok\n".utf8)
        )
        defer { try? FileManager.default.removeItem(at: oversized) }
        XCTAssertThrowsError(try importer.load(oversized)) { error in
            guard case DeckImportError.limitExceeded(.rawCell) = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }

        for data in [
            Data("prompt,answer\n\"unterminated,answer\n".utf8),
            Data([0x70, 0x72, 0x6F, 0x6D, 0x70, 0x74, 0x00, 0x2C, 0x61]),
            Data([0x70, 0x72, 0x6F, 0x6D, 0x70, 0x74, 0x2C, 0x61, 0x0A, 0xFF]),
        ] {
            let url = try temporaryFile(extension: "csv", data: data)
            defer { try? FileManager.default.removeItem(at: url) }
            XCTAssertThrowsError(try importer.load(url))
        }
    }

    func testUTF16StreamingBoundariesAndMalformedCodeUnits() throws {
        let importer = DelimitedDeckImporter(delimiter: ",", ankiHeaderless: false)
        let exactCell = String(repeating: "a", count: ImportLimits.maximumRawCellBytes)
        let exact = try temporaryFile(
            extension: "csv",
            data: utf16LittleEndianData("prompt,answer\n\(exactCell),ok\n")
        )
        defer { try? FileManager.default.removeItem(at: exact) }
        XCTAssertEqual(
            try importer.load(exact).rows.first?.values["prompt"]?.utf8.count,
            ImportLimits.maximumRawCellBytes
        )

        let oversized = try temporaryFile(
            extension: "csv",
            data: utf16LittleEndianData("prompt,answer\n\(exactCell)a,ok\n")
        )
        defer { try? FileManager.default.removeItem(at: oversized) }
        XCTAssertThrowsError(try importer.load(oversized)) { error in
            guard case DeckImportError.limitExceeded(.rawCell) = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }

        let headerUTF16Units = "prompt,answer\n".utf16.count
        let prefix = String(repeating: "x", count: 32_767 - headerUTF16Units)
        let splitSurrogate = try temporaryFile(
            extension: "csv",
            data: utf16LittleEndianData("prompt,answer\n\(prefix)🧠,ok\n")
        )
        defer { try? FileManager.default.removeItem(at: splitSurrogate) }
        XCTAssertTrue(
            try XCTUnwrap(importer.load(splitSurrogate).rows.first?.values["prompt"])
                .hasSuffix("🧠")
        )

        let metadataPrefix = String(repeating: "x", count: 32_766 - headerUTF16Units)
        let splitMetadataSurrogate = try temporaryFile(
            extension: "csv",
            data: utf16LittleEndianData("prompt,answer\n\(metadataPrefix)🧠,ok\n")
        )
        defer { try? FileManager.default.removeItem(at: splitMetadataSurrogate) }
        XCTAssertTrue(
            try XCTUnwrap(importer.load(splitMetadataSurrogate).rows.first?.values["prompt"])
                .hasSuffix("🧠")
        )

        for malformed in [
            Data([0xFF, 0xFE, 0x41]),
            Data([0xFF, 0xFE, 0x00, 0xD8]),
            Data([0xFF, 0xFE, 0x00, 0xDC]),
        ] {
            let url = try temporaryFile(extension: "csv", data: malformed)
            defer { try? FileManager.default.removeItem(at: url) }
            XCTAssertThrowsError(try importer.load(url))
        }
    }

    func testMappedFieldAndAlternativeBoundaries() throws {
        let prompt = String(repeating: "p", count: ImportLimits.maximumPromptBytes)
        let answer = String(repeating: "a", count: ImportLimits.maximumAnswerBytes)
        XCTAssertNoThrow(
            try ImportLimits.validateMappedFields(prompt: prompt, answer: answer, definition: "")
        )
        XCTAssertThrowsError(
            try ImportLimits.validateMappedFields(prompt: "\(prompt)p", answer: "a", definition: "")
        ) { error in
            guard case DeckImportError.limitExceeded(.prompt) = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
        XCTAssertThrowsError(
            try ImportLimits.validateMappedFields(prompt: "p", answer: "\(answer)a", definition: "")
        ) { error in
            guard case DeckImportError.limitExceeded(.answer) = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
        let definition = String(repeating: "d", count: ImportLimits.maximumDefinitionBytes)
        XCTAssertNoThrow(
            try ImportLimits.validateMappedFields(prompt: "p", answer: "a", definition: definition)
        )
        XCTAssertThrowsError(
            try ImportLimits.validateMappedFields(prompt: "p", answer: "a", definition: "\(definition)d")
        ) { error in
            guard case DeckImportError.limitExceeded(.definition) = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }

        let validAlternatives = (0..<ImportLimits.maximumAnswerAlternatives)
            .map { "a\($0)" }
            .joined(separator: ";")
        XCTAssertNoThrow(
            try ImportLimits.validateMappedFields(prompt: "p", answer: validAlternatives, definition: "")
        )
        XCTAssertThrowsError(
            try ImportLimits.validateMappedFields(
                prompt: "p",
                answer: "\(validAlternatives);overflow",
                definition: ""
            )
        ) { error in
            guard case DeckImportError.limitExceeded(.answerAlternatives) = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testXLSXColumnBoundaryAt256And257() throws {
        let valid = try makeXLSX(columns: ImportLimits.maximumColumns)
        defer { try? FileManager.default.removeItem(at: valid) }
        XCTAssertEqual(
            try SpreadsheetDeckImporter(worksheetIndex: 0).load(valid).columns.count,
            ImportLimits.maximumColumns
        )

        let oversized = try makeXLSX(columns: ImportLimits.maximumColumns + 1)
        defer { try? FileManager.default.removeItem(at: oversized) }
        XCTAssertThrowsError(try SpreadsheetDeckImporter(worksheetIndex: 0).load(oversized)) { error in
            guard case DeckImportError.limitExceeded(.columns) = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testNormalizationPropertiesAndPreparedAnswers() {
        let values = [
            "", " ", "ＡＢＣ", "カタカナ", "かたかな", "e\u{301}", "é",
            " punctuation!? ", "emoji 🧠", " mixed\t whitespace\n",
        ]
        for value in values {
            let normalized = AnswerMatcher.normalize(value)
            XCTAssertEqual(AnswerMatcher.normalize(normalized), normalized)
        }

        let prepared = AnswerMatcher.prepare("ガッコウ;がっこう;; ガッコウ ")
        XCTAssertEqual(prepared.normalized, ["がっこう"])
        XCTAssertTrue(AnswerMatcher.evaluate(guess: "ガッコウ", prepared: prepared).correct)

        let longGuess = String(repeating: "a", count: ImportLimits.maximumAnswerBytes)
        let longAnswer = String(repeating: "b", count: ImportLimits.maximumAnswerBytes)
        XCTAssertFalse(
            AnswerMatcher.evaluate(guess: longGuess, prepared: AnswerMatcher.prepare(longAnswer)).almost
        )
    }

    private func temporaryFile(extension fileExtension: String, data: Data) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension(fileExtension)
        try data.write(to: url, options: .atomic)
        return url
    }

    private func utf16LittleEndianData(_ value: String) -> Data {
        var data = Data([0xFF, 0xFE])
        data.append(value.data(using: .utf16LittleEndian) ?? Data())
        return data
    }

    private func makeXLSX(columns: Int) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("xlsx")
        guard let archive = Archive(url: url, accessMode: .create) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let contentTypes = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
          <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
          <Default Extension="xml" ContentType="application/xml"/>
          <Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>
          <Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>
        </Types>
        """
        let packageRelationships = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
          <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>
        </Relationships>
        """
        let workbook = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
          <sheets><sheet name="Limits" sheetId="1" r:id="rId1"/></sheets>
        </workbook>
        """
        let workbookRelationships = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
          <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/>
        </Relationships>
        """
        let headerCells = (0..<columns).map {
            let reference = excelColumn($0)
            return #"<c r="\#(reference)1" t="inlineStr"><is><t>column\#($0)</t></is></c>"#
        }.joined()
        let valueCells = (0..<columns).map {
            let reference = excelColumn($0)
            return #"<c r="\#(reference)2" t="inlineStr"><is><t>value\#($0)</t></is></c>"#
        }.joined()
        let worksheet = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
          <sheetData><row r="1">\(headerCells)</row><row r="2">\(valueCells)</row></sheetData>
        </worksheet>
        """
        try add(Data(contentTypes.utf8), at: "[Content_Types].xml", to: archive)
        try add(Data(packageRelationships.utf8), at: "_rels/.rels", to: archive)
        try add(Data(workbook.utf8), at: "xl/workbook.xml", to: archive)
        try add(Data(workbookRelationships.utf8), at: "xl/_rels/workbook.xml.rels", to: archive)
        try add(Data(worksheet.utf8), at: "xl/worksheets/sheet1.xml", to: archive)
        return url
    }

    private func add(_ data: Data, at path: String, to archive: Archive) throws {
        try archive.addEntry(
            with: path,
            type: .file,
            uncompressedSize: UInt32(data.count)
        ) { position, size in
            data.subdata(in: position..<min(position + size, data.count))
        }
    }

    private func excelColumn(_ zeroBasedIndex: Int) -> String {
        var value = zeroBasedIndex + 1
        var result = ""
        while value > 0 {
            value -= 1
            result.insert(Character(UnicodeScalar(65 + value % 26)!), at: result.startIndex)
            value /= 26
        }
        return result
    }
}
