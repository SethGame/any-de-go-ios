import SwiftUI
import UniformTypeIdentifiers

struct ImportSavePayload {
    let name: String
    let filename: String
    let source: DeckSourceKind
    let cards: [StudyCard]
    let replaceExisting: Bool
}

struct ImportFlowView: View {
    @Environment(\.dismiss) private var dismiss
    let replacingName: String?
    let onSave: (ImportSavePayload) -> Void
    @State private var mode = ImportMode.standard
    @State private var choosingFile = false
    @State private var loading = false
    @State private var error = ""
    @State private var fileURL: URL?
    @State private var preview: ImportPreview?
    @State private var mapping = ColumnMapping(prompt: "", answer: "", definition: nil, difficulty: nil)
    @State private var name = ""
    @State private var importTask: Task<Void, Never>?

    var body: some View {
        NavigationStack {
            Group {
                if let preview { mappingView(preview) }
                else { chooser }
            }
            .navigationTitle("Import Deck")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: supportedTypes) { result in
            switch result { case let .success(url): load(url); case let .failure(error): self.error = error.localizedDescription }
        }
        .onDisappear { importTask?.cancel() }
    }

    private var chooser: some View {
        Form {
            Section("Import mode") {
                Picker("Mode", selection: $mode) { Text("Standard").tag(ImportMode.standard); Text("Kanji mode").tag(ImportMode.kanji) }
                    .pickerStyle(.segmented)
                Text(mode == .kanji ? "Find kanji prompts and kana readings automatically." : "Map your file's columns after import.").font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Button { choosingFile = true } label: { Label("Choose XLSX, CSV, Anki Text, or APKG", systemImage: "doc.badge.plus") }
            }
            if loading { ProgressView("Importing…") }
            if !error.isEmpty { Text(error).foregroundStyle(.red) }
        }
    }

    private func mappingView(_ value: ImportPreview) -> some View {
        Form {
            Section("Deck") { TextField("Deck name", text: $name) }
            if value.worksheetNames.count > 1 {
                Section("Worksheet") {
                    Picker("Worksheet", selection: Binding(get: { value.selectedWorksheetIndex }, set: { reloadSheet($0) })) {
                        ForEach(value.worksheetNames.indices, id: \.self) { Text(value.worksheetNames[$0]).tag($0) }
                    }
                }
            }
            Section("Map columns") {
                columnPicker("Prompt", selection: Binding(get: { mapping.prompt }, set: { mapping.prompt = $0 }))
                columnPicker("Answer", selection: Binding(get: { mapping.answer }, set: { mapping.answer = $0 }))
                optionalColumnPicker("Definition", selection: Binding(get: { mapping.definition }, set: { mapping.definition = $0 }))
                optionalColumnPicker("Difficulty", selection: Binding(get: { mapping.difficulty }, set: { mapping.difficulty = $0 }))
            }
            Section("Preview") {
                ForEach(value.rows.prefix(3)) { row in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(row.values[mapping.prompt, default: "—"]).font(.headline)
                        Text(row.values[mapping.answer, default: "—"]).foregroundStyle(.secondary)
                    }
                }
            }
            if !value.warnings.isEmpty {
                Section("Deck quality") {
                    ForEach(value.warnings) { warning in Label(warning.message, systemImage: "exclamationmark.triangle") }
                    if value.warnings.contains(where: { $0.kind == .duplicatePrompts }) { Button("Remove duplicate prompts") { removeDuplicates() } }
                    if value.warnings.contains(where: { $0.kind == .suspiciousDefinitions }) { Button("Purge long definitions") { purgeDefinitions() } }
                }
            }
            Section {
                if replacingName != nil {
                    Button("Replace Existing Deck") { save(value, replaceExisting: true) }.buttonStyle(.borderedProminent)
                    Button("Save as New Copy") { save(value, replaceExisting: false) }
                } else {
                    Button("Save \(ImportNormalization.cards(from: value, mapping: mapping).count) Cards") { save(value, replaceExisting: false) }.buttonStyle(.borderedProminent)
                }
            }
            if !error.isEmpty { Text(error).foregroundStyle(.red) }
        }
    }

    private func columnPicker(_ title: String, selection: Binding<String>) -> some View {
        Picker(title, selection: selection) { ForEach(preview?.columns ?? []) { Text($0.name).tag($0.id) } }
    }
    private func optionalColumnPicker(_ title: String, selection: Binding<String?>) -> some View {
        Picker(title, selection: selection) { Text("None").tag(String?.none); ForEach(preview?.columns ?? []) { Text($0.name).tag(Optional($0.id)) } }
    }

    private func load(_ url: URL, worksheet: Int = 0) {
        fileURL = url; name = replacingName ?? url.deletingPathExtension().lastPathComponent; loading = true; error = ""
        importTask?.cancel()
        importTask = Task {
            do {
                let imported = try await ImportService.shared.preview(url: url, mode: mode, worksheetIndex: worksheet)
                try Task.checkCancellation()
                await MainActor.run { preview = imported; mapping = ImportNormalization.guessMapping(columns: imported.columns); loading = false }
            } catch is CancellationError { await MainActor.run { loading = false } }
            catch { await MainActor.run { self.error = error.localizedDescription; loading = false } }
        }
    }
    private func save(_ value: ImportPreview, replaceExisting: Bool) {
        do {
            let cards = try ImportNormalization.validatedCards(from: value, mapping: mapping)
            guard !cards.isEmpty, let fileURL else {
                error = "No usable cards found."
                return
            }
            let baseName = name.isEmpty ? fileURL.deletingPathExtension().lastPathComponent : name
            let finalName = replacingName != nil && !replaceExisting ? "\(baseName) Copy" : baseName
            onSave(.init(name: finalName, filename: fileURL.lastPathComponent, source: source(for: fileURL), cards: cards, replaceExisting: replaceExisting))
        } catch {
            self.error = error.localizedDescription
        }
    }
    private func reloadSheet(_ index: Int) { if let fileURL { load(fileURL, worksheet: index) } }
    private func removeDuplicates() {
        guard var value = preview else { return }; var seen = Set<String>()
        value.rows.removeAll { !seen.insert(AnswerMatcher.normalize($0.values[mapping.prompt, default: ""])).inserted }
        value.warnings.removeAll { $0.kind == .duplicatePrompts }; preview = value
    }
    private func purgeDefinitions() {
        guard var value = preview, let column = mapping.definition else { return }
        value.rows = value.rows.map { row in var copy = row; if copy.values[column, default: ""].count > 1_000 { copy.values[column] = "" }; return copy }
        value.warnings.removeAll { $0.kind == .suspiciousDefinitions }; preview = value
    }
    private func source(for url: URL) -> DeckSourceKind {
        return switch url.pathExtension.lowercased() { case "xlsx": .spreadsheet; case "apkg": .ankiPackage; case "txt", "tsv": .ankiText; default: .csv }
    }
    private var supportedTypes: [UTType] {
        [
            .commaSeparatedText,
            .tabSeparatedText,
            .plainText,
            UTType(filenameExtension: "xlsx") ?? UTType(importedAs: "org.openxmlformats.spreadsheetml.sheet"),
            UTType(filenameExtension: "xls") ?? UTType(importedAs: "com.microsoft.excel.xls"),
            UTType(importedAs: "org.anki.apkg"),
        ]
    }
}
