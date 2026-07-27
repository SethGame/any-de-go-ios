import XCTest
import ZIPFoundation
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

    func testModernZstdRejectsTruncationTrailingBytesAndCleansTemporaryFiles() throws {
        let initialTemporaryDirectories = ankiTemporaryDirectories()
        let source = try fixture("modern", extension: "apkg")
        guard let sourceArchive = Archive(url: source, accessMode: .read),
              let collectionEntry = sourceArchive["collection.anki21b"],
              let metaEntry = sourceArchive["meta"]
        else { return XCTFail("Modern fixture is missing package entries.") }
        let collection = try extracted(collectionEntry, from: sourceArchive)
        let meta = try extracted(metaEntry, from: sourceArchive)
        let variants = [
            Data(collection.dropLast(min(16, collection.count))),
            collection + Data([0x00, 0x01, 0x02, 0x03]),
        ]
        for variant in variants {
            let package = try makePackage(meta: meta, collection: variant)
            defer { try? FileManager.default.removeItem(at: package) }
            XCTAssertThrowsError(try AnkiPackageImporter().load(package)) { error in
                guard case DeckImportError.malformedPackage = error else {
                    return XCTFail("Unexpected zstd error: \(error)")
                }
            }
            XCTAssertEqual(ankiTemporaryDirectories(), initialTemporaryDirectories)
        }
    }

    func testModernPackageRejectsNonFileCollectionEntry() throws {
        let source = try fixture("modern", extension: "apkg")
        guard let sourceArchive = Archive(url: source, accessMode: .read),
              let metaEntry = sourceArchive["meta"]
        else { return XCTFail("Modern fixture is missing metadata.") }
        let meta = try extracted(metaEntry, from: sourceArchive)
        let package = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("apkg")
        defer { try? FileManager.default.removeItem(at: package) }
        guard let archive = Archive(url: package, accessMode: .create) else {
            return XCTFail("Could not create test package.")
        }
        try add(meta, at: "meta", type: .file, to: archive)
        try add(Data("elsewhere".utf8), at: "collection.anki21b", type: .symlink, to: archive)
        XCTAssertThrowsError(try AnkiPackageImporter().load(package)) { error in
            guard case DeckImportError.malformedPackage = error else {
                return XCTFail("Unexpected entry-type error: \(error)")
            }
        }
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
            guard case DeckImportError.limitExceeded(.cards) = error else {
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

    private func extracted(_ entry: Entry, from archive: Archive) throws -> Data {
        var result = Data()
        _ = try archive.extract(entry) { result.append($0) }
        return result
    }

    private func makePackage(meta: Data, collection: Data) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("apkg")
        guard let archive = Archive(url: url, accessMode: .create) else {
            throw CocoaError(.fileWriteUnknown)
        }
        try add(meta, at: "meta", type: .file, to: archive)
        try add(collection, at: "collection.anki21b", type: .file, to: archive)
        return url
    }

    private func add(
        _ data: Data,
        at path: String,
        type: Entry.EntryType,
        to archive: Archive
    ) throws {
        try archive.addEntry(
            with: path,
            type: type,
            uncompressedSize: UInt32(data.count)
        ) { position, size in
            data.subdata(in: position..<min(position + size, data.count))
        }
    }

    private func ankiTemporaryDirectories() -> Set<String> {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: FileManager.default.temporaryDirectory,
            includingPropertiesForKeys: nil
        )) ?? []
        return Set(urls.map(\.lastPathComponent).filter { $0.hasPrefix("any-de-go-") })
    }
}
