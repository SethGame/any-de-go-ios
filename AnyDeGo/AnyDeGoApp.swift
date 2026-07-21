import SwiftData
import SwiftUI

@main
struct AnyDeGoApp: App {
    @AppStorage("language") private var language = "en"

    var body: some Scene {
        WindowGroup {
            DeckLibraryView()
                .environment(\.locale, Locale(identifier: language))
        }
        .modelContainer(for: [Deck.self, StudyCard.self])
    }
}
