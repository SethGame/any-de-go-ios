import SwiftUI

struct AutomatedSoakView: View {
    private let launch: GameLaunch
    @State private var isPrepared = false

    init() {
        let rounds = (0..<300).map { index in
            CardSnapshot(
                id: UUID(),
                prompt: "Prompt \(index)",
                answer: "answer",
                definition: "Generated offline soak card \(index)",
                difficulty: index % 8 + 1
            )
        }
        launch = GameLaunch(
            deckID: UUID(),
            deckName: "Generated Soak",
            rounds: rounds,
            configuration: GameConfiguration(
                levels: Array(1...8),
                questionLayout: .custom,
                customQuestionCount: 300,
                secondsPerQuestion: 300,
                lives: 20,
                wrongAnswerPenalty: false,
                skipPolicy: .unlimited,
                promptGrowthEnabled: true
            )
        )
    }

    var body: some View {
        Group {
            if isPrepared {
                GameView(launch: launch, onExit: {}, onChangeSetup: {})
            } else {
                ProgressView()
                    .accessibilityLabel("Preparing generated soak")
            }
        }
        .task {
            await BattleScene.preloadResources()
            AudioController.shared.prepare()
            isPrepared = true
        }
    }
}
