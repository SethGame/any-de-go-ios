import XCTest
@testable import AnyDeGo

final class ImportFixtureTests: XCTestCase {
    func testMultiSheetXLSXPreservesSparseColumns() throws {
        let url = try fixture("multi-sheet", extension: "xlsx")
        let first = try SpreadsheetDeckImporter(worksheetIndex: 0).load(url)
        XCTAssertEqual(first.worksheetNames, ["Sparse Japanese", "Science"])
        XCTAssertEqual(first.columns.map(\.name), ["prompt", "Column 2", "answer", "definition"])
        XCTAssertEqual(first.rows.first?.values["prompt"], "光")
        XCTAssertEqual(first.rows.first?.values["answer"], "ひかり")

        let second = try SpreadsheetDeckImporter(worksheetIndex: 1).load(url)
        XCTAssertEqual(second.selectedWorksheetIndex, 1)
        XCTAssertEqual(second.rows.first?.values["question"], "Powerhouse of the cell")
        XCTAssertEqual(second.rows.first?.values["answer"], "mitochondria")
    }

    func testEncryptedWorkbookSignatureHasActionableError() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("xlsx")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data([0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]).write(to: url)
        XCTAssertThrowsError(try SpreadsheetDeckImporter(worksheetIndex: 0).load(url)) { error in
            guard case DeckImportError.encryptedSpreadsheet = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testLegacyAPKGReadsModelsAndCountsMediaDependentCards() throws {
        let preview = try AnkiPackageImporter().load(try fixture("legacy", extension: "apkg"))
        XCTAssertEqual(preview.rows.count, 2)
        XCTAssertTrue(preview.columns.contains { $0.name == "Front" })
        XCTAssertEqual(preview.rows.first?.values["Front"], "山")
        XCTAssertEqual(preview.rows.first?.values["Back"], "やま;サン")
        XCTAssertEqual(preview.warnings.first(where: { $0.kind == .mediaIgnored })?.count, 1)
    }

    func testModernZstdAPKGReadsMixedNoteTypes() throws {
        let preview = try AnkiPackageImporter().load(try fixture("modern", extension: "apkg"))
        XCTAssertEqual(preview.rows.count, 3)
        XCTAssertTrue(preview.columns.contains { $0.name == "Expression" })
        XCTAssertTrue(preview.columns.contains { $0.name == "Question" })
        XCTAssertEqual(Set(preview.rows.compactMap { $0.values["ankiModel"] }), ["Japanese", "Science"])
        XCTAssertEqual(preview.warnings.first(where: { $0.kind == .mediaIgnored })?.count, 1)
    }

    func testMalformedAndMissingCollectionsAreRejected() throws {
        for name in ["malformed-sqlite", "missing-collection", "meta-less-modern"] {
            XCTAssertThrowsError(try AnkiPackageImporter().load(try fixture(name, extension: "apkg"))) { error in
                guard case DeckImportError.malformedPackage = error else {
                    return XCTFail("Unexpected error for \(name): \(error)")
                }
            }
        }
    }

    func testUnsupportedPackageMetadataVersionIsRejected() throws {
        XCTAssertThrowsError(try AnkiPackageImporter().load(try fixture("unsupported-version", extension: "apkg"))) { error in
            guard case DeckImportError.unsupportedAnkiVersion = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testOversizedAPKGIsRejected() throws {
        XCTAssertThrowsError(try AnkiPackageImporter().load(try fixture("oversized", extension: "apkg"))) { error in
            guard case DeckImportError.tooManyCards = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testTextFixturesImportOffline() throws {
        let csv = try DelimitedDeckImporter(delimiter: ",", ankiHeaderless: false).load(try fixture("quoted", extension: "csv"))
        XCTAssertEqual(csv.rows.first?.values["prompt"], "Hello, world")

        let tsv = try DelimitedDeckImporter(delimiter: "\t", ankiHeaderless: true).load(try fixture("utf16", extension: "tsv"))
        XCTAssertEqual(tsv.rows.first?.values["prompt"], "Ice")

        let text = try DelimitedDeckImporter(delimiter: "\t", ankiHeaderless: true).load(try fixture("headerless", extension: "txt"))
        XCTAssertEqual(text.rows.count, 2)
    }

    private func fixture(_ name: String, extension fileExtension: String) throws -> URL {
        let bundle = Bundle(for: Self.self)
        return try XCTUnwrap(
            bundle.url(forResource: name, withExtension: fileExtension, subdirectory: "Fixtures")
                ?? bundle.url(forResource: name, withExtension: fileExtension),
            "Fixture \(name).\(fileExtension) is not in the test bundle."
        )
    }
}
