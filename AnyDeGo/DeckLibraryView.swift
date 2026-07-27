import SwiftData
import SwiftUI

struct GameLaunch: Identifiable {
    let id = UUID()
    let deckID: UUID
    let deckName: String
    let rounds: [CardSnapshot]
    let configuration: GameConfiguration
}

struct DeckLibraryView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Deck.updatedAt, order: .reverse) private var decks: [Deck]
    @State private var importing = false
    @State private var replacing: Deck?
    @State private var setupDeck: Deck?
    @State private var launch: GameLaunch?
    @State private var pendingLaunch: GameLaunch?
    @State private var settings = false
    @State private var renameDeck: Deck?
    @State private var renameText = ""
    @State private var persistenceError = ""

    var body: some View {
        NavigationStack {
            Group {
                if decks.isEmpty { ContentUnavailableView("No Decks", systemImage: "rectangle.stack.badge.plus", description: Text("Import a study deck to begin.")) }
                else {
                    List {
                        ForEach(decks) { deck in
                            Button { setupDeck = deck } label: {
                                HStack(spacing: 14) {
                                    Image(systemName: deck.sourceKind == .builtIn ? "sparkles.rectangle.stack" : "rectangle.stack.fill")
                                        .font(.title2).foregroundStyle(.orange)
                                    VStack(alignment: .leading) {
                                        Text(deck.name).font(.headline)
                                        Text("\(deck.cards.count) cards · \(sourceLabel(deck.sourceKind))").font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer(); Image(systemName: "play.fill").foregroundStyle(.tint)
                                }.padding(.vertical, 5)
                            }
                            .contextMenu {
                                Button("Rename", systemImage: "pencil") { renameDeck = deck; renameText = deck.name }
                                Button("Duplicate", systemImage: "plus.square.on.square") { perform { try DeckLibraryOperations.duplicate(deck, in: context) } }
                                Button("Re-import", systemImage: "arrow.triangle.2.circlepath") { replacing = deck; importing = true }
                                Button("Delete", systemImage: "trash", role: .destructive) { perform { try DeckLibraryOperations.delete(deck, in: context) } }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Any De Go")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Settings", systemImage: "gearshape") { settings = true } }
                ToolbarItem(placement: .topBarTrailing) { Button("Import", systemImage: "square.and.arrow.down") { replacing = nil; importing = true } }
            }
        }
        .task {
            do { try StarterDecks.seedIfNeeded(in: context) }
            catch { persistenceError = error.localizedDescription }
        }
        .sheet(isPresented: $settings) { SettingsView() }
        .sheet(isPresented: $importing) {
            ImportFlowView(replacingName: replacing?.name) { payload in
                perform { try DeckLibraryOperations.save(payload, replacing: payload.replaceExisting ? replacing : nil, in: context) }
                importing = false
                replacing = nil
            }
        }
        .sheet(item: $setupDeck, onDismiss: presentPendingLaunch) { deck in
            GameSetupView(deck: deck) { config, rounds in
                pendingLaunch = GameLaunch(
                    deckID: deck.id,
                    deckName: deck.name,
                    rounds: rounds,
                    configuration: config
                )
                setupDeck = nil
            }
        }
        .fullScreenCover(item: $launch) { launch in
            GameView(
                launch: launch,
                onExit: { self.launch = nil },
                onChangeSetup: {
                    self.launch = nil
                    Task { @MainActor in
                        await Task.yield()
                        setupDeck = decks.first { $0.id == launch.deckID }
                    }
                }
            )
        }
        .alert("Rename Deck", isPresented: Binding(get: { renameDeck != nil }, set: { if !$0 { renameDeck = nil } })) {
            TextField("Deck name", text: $renameText)
            Button("Cancel", role: .cancel) { renameDeck = nil }
            Button("Save") {
                if let renameDeck { perform { try DeckLibraryOperations.rename(renameDeck, to: renameText, in: context) } }
                renameDeck = nil
            }
        }
        .alert("Unable to Save", isPresented: Binding(get: { !persistenceError.isEmpty }, set: { if !$0 { persistenceError = "" } })) {
            Button("OK", role: .cancel) { persistenceError = "" }
        } message: { Text(persistenceError) }
    }

    private func sourceLabel(_ source: DeckSourceKind) -> String {
        return switch source {
        case .builtIn: String(localized: "Starter")
        case .csv: String(localized: "CSV")
        case .spreadsheet: String(localized: "XLSX")
        case .ankiText: String(localized: "Anki Text")
        case .ankiPackage: String(localized: "Anki APKG")
        }
    }

    private func presentPendingLaunch() {
        guard let pendingLaunch else { return }
        launch = pendingLaunch
        self.pendingLaunch = nil
    }

    private func perform(_ operation: () throws -> Void) {
        do { try operation() }
        catch { persistenceError = error.localizedDescription }
    }
}

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("language") private var language = "en"
    @AppStorage("lives") private var lives = 3
    @AppStorage("seconds") private var seconds = 15
    @AppStorage("soundEffects") private var soundEffects = true
    @AppStorage("musicEnabled") private var musicEnabled = true
    @AppStorage("musicVolume") private var musicVolume = 0.45
    @AppStorage("wrongAnswerPenalty") private var wrongAnswerPenalty = false
    @AppStorage("promptGrowth") private var promptGrowth = true
    @AppStorage("animationIntensity") private var animationIntensity = "normal"
    @AppStorage("skipPolicy") private var skipPolicy = SkipPolicy.oncePerLevel.rawValue

    var body: some View {
        NavigationStack {
            Form {
                Picker("Language", selection: $language) { Text("English").tag("en"); Text("日本語").tag("ja") }
                Stepper("Lives: \(lives)", value: $lives, in: 1...20)
                Stepper("Seconds per question: \(seconds)", value: $seconds, in: 3...300)
                Toggle("Wrong answers cost a life", isOn: $wrongAnswerPenalty)
                Toggle("Prompt growth", isOn: $promptGrowth)
                Toggle("Sound effects", isOn: $soundEffects)
                Toggle("Music", isOn: $musicEnabled)
                if musicEnabled { Slider(value: $musicVolume, in: 0...1) { Text("Music volume") } }
                Picker("Skip behavior", selection: $skipPolicy) {
                    Text("Once per level").tag(SkipPolicy.oncePerLevel.rawValue)
                    Text("Unlimited").tag(SkipPolicy.unlimited.rawValue)
                    Text("Off").tag(SkipPolicy.off.rawValue)
                }
                Picker("Animation", selection: $animationIntensity) {
                    Text("Normal").tag("normal"); Text("Reduced").tag("reduced"); Text("Off").tag("off")
                }
            }.navigationTitle("Settings").toolbar { Button("Done") { dismiss() } }
        }
    }
}
