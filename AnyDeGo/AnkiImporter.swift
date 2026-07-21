import Foundation
import SQLite3
import ZIPFoundation
import libzstd

struct AnkiPackageImporter: DeckImporter {
    func canImport(_ url: URL) -> Bool { url.pathExtension.lowercased() == "apkg" }
    func preview(_ url: URL, mode: ImportMode) async throws -> ImportPreview { try load(url) }

    func load(_ url: URL) throws -> ImportPreview {
        do {
            guard let archive = Archive(url: url, accessMode: .read) else { throw DeckImportError.malformedPackage }
            let package = try collectionEntry(in: archive)
            let entry = package.entry
            guard entry.type == .file, entry.uncompressedSize <= 1_073_741_824 else { throw DeckImportError.malformedPackage }

            let temporaryDirectory = FileManager.default.temporaryDirectory.appendingPathComponent("any-de-go-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

            let extracted = temporaryDirectory.appendingPathComponent(package.zstdCompressed ? "collection.zstd" : "collection.sqlite")
            guard FileManager.default.createFile(atPath: extracted.path, contents: nil) else { throw DeckImportError.malformedPackage }
            do {
                let output = try FileHandle(forWritingTo: extracted)
                defer { try? output.close() }
                _ = try archive.extract(entry) { chunk in
                    if Task<Never, Never>.isCancelled { throw CancellationError() }
                    try output.write(contentsOf: chunk)
                }
            }

            let collection: URL
            if package.zstdCompressed {
                collection = temporaryDirectory.appendingPathComponent("collection.sqlite")
                try decompressZstd(from: extracted, to: collection)
            } else {
                collection = extracted
            }
            return try readCollection(collection, archive: archive)
        } catch let error as DeckImportError { throw error }
        catch is CancellationError { throw CancellationError() }
        catch { throw DeckImportError.malformedPackage }
    }

    private func collectionEntry(in archive: Archive) throws -> (entry: Entry, zstdCompressed: Bool) {
        if let metaEntry = archive["meta"] {
            guard metaEntry.type == .file, metaEntry.uncompressedSize <= 1_024 else { throw DeckImportError.malformedPackage }
            var data = Data()
            _ = try archive.extract(metaEntry) { data.append($0) }
            guard let version = packageVersion(from: data) else { throw DeckImportError.malformedPackage }
            let name: String
            let compressed: Bool
            switch version {
            case 1: name = "collection.anki2"; compressed = false
            case 2: name = "collection.anki21"; compressed = false
            case 3: name = "collection.anki21b"; compressed = true
            default: throw DeckImportError.unsupportedAnkiVersion
            }
            guard let entry = archive[name] else { throw DeckImportError.malformedPackage }
            return (entry, compressed)
        }
        if let entry = archive["collection.anki21"] { return (entry, false) }
        if let entry = archive["collection.anki2"] { return (entry, false) }
        throw DeckImportError.malformedPackage
    }

    private func packageVersion(from data: Data) -> Int? {
        var index = data.startIndex
        guard readVarint(from: data, index: &index) == 8,
              let version = readVarint(from: data, index: &index),
              index == data.endIndex else { return nil }
        return Int(version)
    }

    private func readVarint(from data: Data, index: inout Data.Index) -> UInt64? {
        var result: UInt64 = 0
        var shift: UInt64 = 0
        while index < data.endIndex, shift < 64 {
            let byte = data[index]
            data.formIndex(after: &index)
            result |= UInt64(byte & 0x7F) << shift
            if byte & 0x80 == 0 { return result }
            shift += 7
        }
        return nil
    }

    private func decompressZstd(from sourceURL: URL, to destinationURL: URL) throws {
        guard let stream = ZSTD_createDStream() else { throw DeckImportError.malformedPackage }
        defer { ZSTD_freeDStream(stream) }
        guard ZSTD_isError(ZSTD_initDStream(stream)) == 0 else { throw DeckImportError.malformedPackage }
        guard FileManager.default.createFile(atPath: destinationURL.path, contents: nil) else { throw DeckImportError.malformedPackage }
        let source = try FileHandle(forReadingFrom: sourceURL)
        let destination = try FileHandle(forWritingTo: destinationURL)
        defer { try? source.close(); try? destination.close() }

        var decodedBytes = 0
        var remaining = 1
        while let data = try source.read(upToCount: Int(ZSTD_DStreamInSize())), !data.isEmpty {
            if Task<Never, Never>.isCancelled { throw CancellationError() }
            try data.withUnsafeBytes { sourceBytes in
                var input = ZSTD_inBuffer(src: sourceBytes.baseAddress, size: sourceBytes.count, pos: 0)
                while input.pos < input.size {
                    var chunk = [UInt8](repeating: 0, count: Int(ZSTD_DStreamOutSize()))
                    var produced = Data()
                    remaining = chunk.withUnsafeMutableBytes { destinationBytes in
                        var output = ZSTD_outBuffer(dst: destinationBytes.baseAddress, size: destinationBytes.count, pos: 0)
                        let result = ZSTD_decompressStream(stream, &output, &input)
                        if ZSTD_isError(result) == 0, output.pos > 0 {
                            produced = Data(destinationBytes.prefix(output.pos))
                        }
                        return result
                    }
                    if !produced.isEmpty {
                        try destination.write(contentsOf: produced)
                        decodedBytes += produced.count
                    }
                    guard ZSTD_isError(remaining) == 0, decodedBytes <= 1_073_741_824 else { throw DeckImportError.malformedPackage }
                }
            }
        }
        guard remaining == 0, decodedBytes > 0 else { throw DeckImportError.malformedPackage }
    }

    private func readCollection(_ url: URL, archive: Archive) throws -> ImportPreview {
        var database: OpaquePointer?
        guard sqlite3_open_v2(url.path, &database, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let database else { throw DeckImportError.malformedPackage }
        defer { sqlite3_close(database) }
        let modern = tableExists("fields", db: database) && tableExists("notetypes", db: database)
        let modelFields = modern ? try modernFields(db: database) : try legacyFields(db: database)
        let modelNames = modern ? try modernNames(db: database) : try legacyNames(db: database)
        var headers = ["ankiModel", "tags"]
        modelFields.values.flatMap { $0 }.forEach { if !headers.contains($0) { headers.append($0) } }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, "SELECT mid, tags, flds FROM notes", -1, &statement, nil) == SQLITE_OK, let statement else { throw DeckImportError.malformedPackage }
        defer { sqlite3_finalize(statement) }
        var rows: [ImportedRow] = [], mediaCount = 0
        var stepResult = sqlite3_step(statement)
        while stepResult == SQLITE_ROW {
            let mid = sqlite3_column_int64(statement, 0)
            let tags = string(statement, 1)
            let fields = string(statement, 2).components(separatedBy: "\u{1f}")
            let names = modelFields[mid] ?? fields.indices.map { "Field \($0 + 1)" }
            var values = ["ankiModel": modelNames[mid] ?? String(mid), "tags": tags]
            var referencesMedia = false
            for (index, field) in fields.enumerated() {
                let name = index < names.count ? names[index] : "Field \(index + 1)"
                if field.contains("[sound:") || field.range(of: #"<img\b"#, options: [.regularExpression, .caseInsensitive]) != nil { referencesMedia = true }
                values[name] = KanjiDeckNormalizer.cleanText(field)
            }
            if referencesMedia { mediaCount += 1 }
            rows.append(.init(values: values))
            if rows.count > 100_000 { throw DeckImportError.tooManyCards }
            stepResult = sqlite3_step(statement)
        }
        guard stepResult == SQLITE_DONE else { throw DeckImportError.malformedPackage }
        guard !rows.isEmpty else { throw DeckImportError.empty }
        var warnings: [ImportWarning] = []
        if mediaCount > 0 { warnings.append(.init(kind: .mediaIgnored, count: mediaCount, message: String(localized: "Media was ignored on \(mediaCount) cards."))) }
        return .init(columns: headers.map { .init(id: $0, name: $0) }, rows: rows, warnings: warnings)
    }

    private func tableExists(_ name: String, db: OpaquePointer) -> Bool {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, "SELECT 1 FROM sqlite_master WHERE type='table' AND name=?", -1, &statement, nil) == SQLITE_OK else { return false }
        sqlite3_bind_text(statement, 1, name, -1, SQLITE_TRANSIENT)
        return sqlite3_step(statement) == SQLITE_ROW
    }

    private func modernFields(db: OpaquePointer) throws -> [Int64: [String]] {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT ntid, name FROM fields ORDER BY ntid, ord", -1, &statement, nil) == SQLITE_OK, let statement else { throw DeckImportError.malformedPackage }
        defer { sqlite3_finalize(statement) }
        var result: [Int64: [String]] = [:]
        while sqlite3_step(statement) == SQLITE_ROW { result[sqlite3_column_int64(statement, 0), default: []].append(string(statement, 1)) }
        return result
    }

    private func modernNames(db: OpaquePointer) throws -> [Int64: String] { try idNameQuery("SELECT id, name FROM notetypes", db: db) }

    private func legacyFields(db: OpaquePointer) throws -> [Int64: [String]] {
        let models = try legacyModels(db: db)
        return models.reduce(into: [:]) { result, pair in
            guard let id = Int64(pair.key), let model = pair.value as? [String: Any], let fields = model["flds"] as? [[String: Any]] else { return }
            result[id] = fields.sorted { ($0["ord"] as? Int ?? 0) < ($1["ord"] as? Int ?? 0) }.map { $0["name"] as? String ?? "Field" }
        }
    }

    private func legacyNames(db: OpaquePointer) throws -> [Int64: String] {
        try legacyModels(db: db).reduce(into: [:]) { result, pair in
            if let id = Int64(pair.key), let model = pair.value as? [String: Any] { result[id] = model["name"] as? String ?? pair.key }
        }
    }

    private func legacyModels(db: OpaquePointer) throws -> [String: Any] {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT models FROM col LIMIT 1", -1, &statement, nil) == SQLITE_OK, let statement, sqlite3_step(statement) == SQLITE_ROW else { throw DeckImportError.malformedPackage }
        defer { sqlite3_finalize(statement) }
        let data = Data(string(statement, 0).utf8)
        return (try JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }

    private func idNameQuery(_ sql: String, db: OpaquePointer) throws -> [Int64: String] {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { throw DeckImportError.malformedPackage }
        defer { sqlite3_finalize(statement) }
        var result: [Int64: String] = [:]
        while sqlite3_step(statement) == SQLITE_ROW { result[sqlite3_column_int64(statement, 0)] = string(statement, 1) }
        return result
    }

    private func string(_ statement: OpaquePointer, _ index: Int32) -> String {
        guard let text = sqlite3_column_text(statement, index) else { return "" }
        return String(cString: text)
    }
}

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
