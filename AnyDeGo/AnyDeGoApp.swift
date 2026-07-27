import SwiftData
import SwiftUI

@main
struct AnyDeGoApp: App {
    @AppStorage("language") private var language = "en"
    private let modelContainer: ModelContainer

    init() {
        if let applicationSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            try? FileManager.default.createDirectory(at: applicationSupport, withIntermediateDirectories: true)
        }
        do {
            modelContainer = try ModelContainer(for: Deck.self, StudyCard.self)
        } catch {
            fatalError("Unable to open the on-device deck library: \(error.localizedDescription)")
        }
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if ProcessInfo.processInfo.arguments.contains("--automated-soak") {
                    AutomatedSoakView()
                } else {
                    DeckLibraryView()
                }
            }
            .environment(\.locale, Locale(identifier: language))
            .task { AudioController.shared.prepare() }
        }
        .modelContainer(modelContainer)
    }
}
