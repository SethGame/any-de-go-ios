import SpriteKit
import SwiftUI

struct GameSetupView: View {
    @Environment(\.dismiss) private var dismiss
    let deck: Deck
    let onStart: (GameConfiguration, [CardSnapshot]) -> Void
    @State private var mode = DifficultyMode.normal
    @State private var customLevels = Set([1, 2, 3, 4])
    @State private var layout = QuestionLayout.seven
    @State private var customCount = 10
    @State private var error = ""
    @AppStorage("lives") private var lives = 3
    @AppStorage("seconds") private var seconds = 15
    @AppStorage("wrongAnswerPenalty") private var wrongAnswerPenalty = false
    @AppStorage("promptGrowth") private var promptGrowth = true
    @AppStorage("skipPolicy") private var skipPolicy = SkipPolicy.oncePerLevel.rawValue

    var levels: [Int] { mode == .custom ? customLevels.sorted() : mode.defaultLevels }

    var body: some View {
        NavigationStack {
            Form {
                Section("Difficulty") {
                    Picker("Mode", selection: $mode) {
                        Text("Normal").tag(DifficultyMode.normal); Text("Hard").tag(DifficultyMode.hard)
                        Text("Very Hard").tag(DifficultyMode.veryHard); Text("Extreme").tag(DifficultyMode.extreme)
                        Text("Custom").tag(DifficultyMode.custom)
                    }
                    if mode == .custom {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4)) {
                            ForEach(1...8, id: \.self) { level in
                                Button { if customLevels.contains(level) { customLevels.remove(level) } else { customLevels.insert(level) } } label: {
                                    Text("Lv \(level)").frame(maxWidth: .infinity).padding(7).background(customLevels.contains(level) ? Color.orange : Color.secondary.opacity(0.15), in: .rect(cornerRadius: 8))
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                }
                Section("Questions") {
                    Picker("Layout", selection: $layout) {
                        Text("7").tag(QuestionLayout.seven); Text("10").tag(QuestionLayout.ten)
                        Text("16").tag(QuestionLayout.sixteen); Text("Custom").tag(QuestionLayout.custom)
                    }.pickerStyle(.segmented)
                    if layout == .custom { Stepper("Question count: \(customCount)", value: $customCount, in: 1...300) }
                    Text("Maximum unique cards available: \(min(availableCount, 300))").font(.caption).foregroundStyle(.secondary)
                }
                Section("Rules") {
                    Stepper("Lives: \(lives)", value: $lives, in: 1...20)
                    Stepper("Time: \(seconds) seconds", value: $seconds, in: 3...300)
                    Toggle("Wrong answers cost a life", isOn: $wrongAnswerPenalty)
                    Toggle("Prompt growth", isOn: $promptGrowth)
                    Picker("Skip behavior", selection: $skipPolicy) {
                        Text("Once per level").tag(SkipPolicy.oncePerLevel.rawValue)
                        Text("Unlimited").tag(SkipPolicy.unlimited.rawValue)
                        Text("Off").tag(SkipPolicy.off.rawValue)
                    }
                }
                if !error.isEmpty { Text(error).foregroundStyle(.red) }
                Button("Start Game") { start() }
                    .buttonStyle(.borderedProminent)
                    .disabled(levels.isEmpty || availableCount == 0 || (layout == .custom && customCount > availableCount))
            }
            .navigationTitle(deck.name)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }

    private var availableCount: Int { deck.cards.filter { levels.contains($0.difficulty) }.count }
    private func start() {
        let configuration = GameConfiguration(levels: levels, questionLayout: layout, customQuestionCount: customCount, secondsPerQuestion: seconds, lives: lives, wrongAnswerPenalty: wrongAnswerPenalty, skipPolicy: SkipPolicy(rawValue: skipPolicy) ?? .oncePerLevel, promptGrowthEnabled: promptGrowth)
        do { onStart(configuration, try GameBuilder.makeRounds(cards: deck.snapshots, configuration: configuration)) }
        catch { self.error = error.localizedDescription }
    }
}

struct GameView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    let launch: GameLaunch
    let onExit: () -> Void
    let onChangeSetup: () -> Void
    @State private var session: GameSessionController
    @State private var scene = BattleScene(size: CGSize(width: 1_200, height: 700))
    @State private var answer = ""
    @State private var resumeCountdown = 0
    @State private var resumeTask: Task<Void, Never>?
    @FocusState private var answerFocused: Bool
    @ScaledMetric(relativeTo: .largeTitle) private var promptFontSize = 64
    @AppStorage("animationIntensity") private var animationIntensity = "normal"

    init(launch: GameLaunch, onExit: @escaping () -> Void, onChangeSetup: @escaping () -> Void) {
        self.launch = launch; self.onExit = onExit; self.onChangeSetup = onChangeSetup
        _session = State(initialValue: GameSessionController(rounds: launch.rounds, configuration: launch.configuration))
    }

    private var stageIndex: Int {
        guard let level = session.currentCard?.difficulty, let index = launch.configuration.levels.firstIndex(of: level) else { return 0 }
        return min(index, 3)
    }

    var body: some View {
        ZStack {
            SpriteView(scene: scene).ignoresSafeArea()
            LinearGradient(colors: [.black.opacity(0.05), .black.opacity(0.55)], startPoint: .top, endPoint: .bottom).ignoresSafeArea()
            VStack(spacing: 18) {
                hud
                Spacer()
                if let card = session.currentCard { prompt(card) }
                Spacer()
                answerArea
            }.padding()
            if session.isFinished {
                FinalResultsView(
                    deckName: launch.deckName,
                    results: session.results,
                    score: session.score,
                    onReplay: replay,
                    onChangeSetup: onChangeSetup,
                    onExit: onExit
                )
            }
            else if let retry = session.pendingRetry { retryOverlay(retry) }
            if resumeCountdown > 0 {
                Color.black.opacity(0.65).ignoresSafeArea(); Text("\(resumeCountdown)").font(.system(size: 110, weight: .black, design: .rounded)).foregroundStyle(.white)
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            updateAnimationMode(); scene.setStage(stageIndex)
            AudioController.shared.startMusic(stage: stageIndex); AudioController.shared.play(.appear); session.start(); answerFocused = true
        }
        .onChange(of: session.index) { _, _ in
            let changedStage = scene.setStage(stageIndex)
            AudioController.shared.play(changedStage ? .appear : .charge)
            AudioController.shared.startMusic(stage: stageIndex); answer = ""; answerFocused = true
        }
        .onChange(of: session.secondsLeft) { _, seconds in
            if seconds == 5 { AudioController.shared.play(.warning) }
        }
        .onChange(of: session.pendingRetry?.id) { _, _ in
            if session.pendingRetry?.status == .timedOut { AudioController.shared.play(.timeout) }
        }
        .onChange(of: systemReduceMotion) { _, _ in updateAnimationMode() }
        .onChange(of: animationIntensity) { _, _ in updateAnimationMode() }
        .onChange(of: scenePhase) { _, phase in handleScenePhase(phase) }
        .onDisappear { resumeTask?.cancel(); AudioController.shared.stopMusic(); session.pause() }
    }

    private var hud: some View {
        ViewThatFits(in: .horizontal) {
            HStack {
                Label("\(session.score)", systemImage: "star.fill")
                Spacer()
                progressBar
                Spacer()
                statusLabels
            }
            VStack(spacing: 8) {
                HStack { Label("\(session.score)", systemImage: "star.fill"); Spacer(); statusLabels }
                progressBar
            }
        }
        .font(.headline.monospacedDigit()).padding().background(.black.opacity(0.65), in: .rect(cornerRadius: 14))
    }

    private var progressBar: some View {
        ProgressView(value: Double(session.index), total: Double(max(session.rounds.count, 1)))
            .tint(.orange)
            .frame(maxWidth: 420)
            .accessibilityLabel("Game progress")
            .accessibilityValue("\(session.index) of \(session.rounds.count)")
    }

    private var statusLabels: some View {
        HStack {
            Label("\(session.lives)", systemImage: "person.fill").accessibilityLabel("Lives: \(session.lives)")
            Label("\(session.secondsLeft)", systemImage: "timer")
                .foregroundStyle(session.secondsLeft <= 5 ? .red : .white)
                .accessibilityLabel("Time remaining: \(session.secondsLeft) seconds")
        }
    }

    private func prompt(_ card: CardSnapshot) -> some View {
        let elapsed = 1 - Double(session.secondsLeft) / Double(max(launch.configuration.secondsPerQuestion, 1))
        let scale = launch.configuration.promptGrowthEnabled && !systemReduceMotion && animationIntensity == "normal" ? 1 + elapsed * 0.35 : 1
        return VStack(spacing: 8) {
            Text("LEVEL \(card.difficulty)").font(.caption.bold()).tracking(3)
            Text(card.prompt).font(.system(size: promptFontSize, weight: .black, design: .rounded)).lineLimit(3).minimumScaleFactor(0.35).multilineTextAlignment(.center).scaleEffect(scale)
                .shadow(color: .black, radius: 5, y: 3).animation(animationIntensity == "off" ? nil : .linear(duration: 1), value: session.secondsLeft)
        }.foregroundStyle(.white).accessibilityElement(children: .combine).accessibilityLabel("Prompt: \(card.prompt)")
    }

    private var answerArea: some View {
        VStack(spacing: 8) {
            if !session.previousWrongAnswer.isEmpty {
                Text("Previous answer: \(session.previousWrongAnswer)")
                    .foregroundStyle(.yellow)
                    .accessibilityIdentifier("previous-answer")
            }
            if session.almost { Text("Almost — check the reading or spelling.").foregroundStyle(.yellow).fontWeight(.bold) }
            ViewThatFits(in: .horizontal) {
                HStack { answerField; answerButtons }
                VStack { answerField; answerButtons }
            }.frame(maxWidth: 760)
        }.padding().background(.black.opacity(0.48), in: .rect(cornerRadius: 16))
    }

    private var answerField: some View {
        TextField("Your answer", text: $answer).textFieldStyle(.roundedBorder).foregroundStyle(.black).font(.title3)
            .focused($answerFocused).submitLabel(.go).onSubmit(submit)
            .accessibilityIdentifier("answer-field")
    }

    private var answerButtons: some View {
        HStack {
            Button("Submit", action: submit).buttonStyle(.borderedProminent).tint(.orange)
            Button("Skip", action: skip).buttonStyle(.bordered).disabled(!session.canSkip)
        }
    }

    private func submit() {
        let guess = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !guess.isEmpty else { skip(); return }
        let evaluation = session.submit(guess)
        if evaluation.correct {
            let final = session.isFinished
            scene.impact(final: final)
            AudioController.shared.play(final ? .finalExplosion : .correct)
        }
        else { AudioController.shared.play(evaluation.almost ? .warning : .miss) }
        answer = ""
    }
    private func skip() {
        guard session.canSkip else { return }
        session.skip(); AudioController.shared.play(.skip); answer = ""
    }

    private func retryOverlay(_ result: RoundResult) -> some View {
        Color.black.opacity(0.72).ignoresSafeArea().overlay {
            VStack(spacing: 14) {
                Text(result.status == .timedOut ? "Time's Up" : "Not Quite").font(.largeTitle.bold())
                Text(result.card.prompt).font(.title2)
                Text(result.card.answer).font(.title.bold()).foregroundStyle(.orange)
                if !result.card.definition.isEmpty { Text(result.card.definition).foregroundStyle(.secondary).multilineTextAlignment(.center) }
                Button("Continue") { session.continueAfterMiss(); AudioController.shared.play(.charge); answerFocused = true }.buttonStyle(.borderedProminent).tint(.orange)
            }.padding(28).frame(maxWidth: 520).background(.regularMaterial, in: .rect(cornerRadius: 20))
        }.foregroundStyle(.white)
    }

    private func handleScenePhase(_ phase: ScenePhase) {
        resumeTask?.cancel()
        resumeTask = nil
        if phase != .active {
            resumeCountdown = 0
            session.pause(); AudioController.shared.pause(); return
        }
        guard session.isPaused, !session.isFinished else { return }
        if session.pendingRetry != nil {
            AudioController.shared.resume()
            return
        }
        resumeTask = Task { @MainActor in
            for value in stride(from: 3, through: 1, by: -1) {
                guard !Task.isCancelled else { return }
                resumeCountdown = value
                do { try await Task.sleep(for: .seconds(1)) }
                catch { return }
            }
            guard !Task.isCancelled, scenePhase == .active else { return }
            resumeCountdown = 0
            session.resume(); AudioController.shared.resume(); answerFocused = true
        }
    }

    private func updateAnimationMode() {
        let selected = BattleAnimationMode(rawValue: animationIntensity) ?? .normal
        scene.animationMode = selected == .off ? .off : (systemReduceMotion ? .reduced : selected)
    }

    private func replay() {
        resumeTask?.cancel()
        answer = ""
        session = GameSessionController(rounds: launch.rounds, configuration: launch.configuration)
        scene.setStage(stageIndex, force: true)
        AudioController.shared.play(.appear)
        AudioController.shared.startMusic(stage: stageIndex)
        session.start()
        answerFocused = true
    }
}

struct FinalResultsView: View {
    let deckName: String
    let results: [RoundResult]
    let score: Int
    let onReplay: () -> Void
    let onChangeSetup: () -> Void
    let onExit: () -> Void
    @State private var expanded = false

    var body: some View {
        Color.black.opacity(0.88).ignoresSafeArea().overlay {
            ScrollView {
                VStack(spacing: 18) {
                    Text("Final Results").font(.largeTitle.bold())
                    Text(deckName).foregroundStyle(.secondary)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 74), spacing: 8)], spacing: 8) {
                        summary("Played", results.count)
                        summary("Correct", score)
                        summary("Missed", results.filter { $0.status == .wrong || $0.status == .skipped }.count)
                        summary("Timed out", results.filter { $0.status == .timedOut }.count)
                    }
                    DisclosureGroup("Review answers", isExpanded: $expanded) {
                        ForEach(results) { result in
                            VStack(alignment: .leading) {
                                Text(result.card.prompt).font(.headline)
                                Text(result.card.answer).foregroundStyle(result.status == .correct ? .green : .orange)
                                if !result.card.definition.isEmpty { Text(result.card.definition).font(.caption).foregroundStyle(.secondary) }
                            }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 5)
                        }
                    }.frame(maxWidth: 700)
                    ViewThatFits(in: .horizontal) {
                        HStack { resultButtons }
                        VStack { resultButtons }
                    }
                }.padding(28)
            }
        }.foregroundStyle(.white)
    }
    private func summary(_ label: String, _ number: Int) -> some View { VStack { Text("\(number)").font(.title.bold()); Text(label).font(.caption) }.frame(minWidth: 74).padding().background(.white.opacity(0.1), in: .rect(cornerRadius: 12)) }

    @ViewBuilder private var resultButtons: some View {
        Button("Replay", action: onReplay).buttonStyle(.borderedProminent).tint(.orange)
        Button("Change Setup", action: onChangeSetup).buttonStyle(.bordered)
        Button("Back to Decks", action: onExit).buttonStyle(.bordered)
    }
}
