import AVFoundation
import CoreHaptics
import OSLog
import UIKit

enum GameSound: String, CaseIterable, Hashable, Sendable {
    case menu, warning, appear, charge, correct, miss, timeout, skip, explosion, finalExplosion

    var assetName: String {
        switch self {
        case .finalExplosion: "sfx-final-explosion"
        default: "sfx-\(rawValue)"
        }
    }
}

enum AudioAssetManifest {
    static let effectNames = Dictionary(uniqueKeysWithValues: GameSound.allCases.map { ($0, $0.assetName) })
    static let musicNames = Dictionary(uniqueKeysWithValues: (0..<4).map { ($0, "music-stage-\($0 + 1)") })
}

@MainActor
final class AudioController {
    static let shared = AudioController()

    private static let effectNodeCount = 4
    private let engine = AVAudioEngine()
    private let effects = (0..<effectNodeCount).map { _ in AVAudioPlayerNode() }
    private let music = AVAudioPlayerNode()
    private var effectBuffers: [GameSound: AVAudioPCMBuffer] = [:]
    private var musicBuffers: [Int: AVAudioPCMBuffer] = [:]
    private var nextEffectNode = 0
    private(set) var isPrepared = false
    private var configured = false
    private var activeStage: Int?
    private var wasMusicPlayingBeforePause = false
    private var isPaused = false
    private var configurationObserver: NSObjectProtocol?
    private var hapticEngine: CHHapticEngine?
    private let logger = Logger(subsystem: "com.sethgame.anydego", category: "Audio")

    private init() {
        configurationObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: engine,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.recoverAfterConfigurationChange()
            }
        }
    }

    var preparedEffectCount: Int { effectBuffers.count }
    var preparedMusicCount: Int { musicBuffers.count }

    func prepare() {
        guard !isPrepared else { return }
        let signpost = GameplaySignposts.begin("AudioPreparation")
        defer { GameplaySignposts.end("AudioPreparation", signpost) }

        for sound in GameSound.allCases {
            if let buffer = loadBuffer(named: sound.assetName) {
                effectBuffers[sound] = buffer
            } else {
                logger.error("Unable to preload effect \(sound.assetName, privacy: .public)")
            }
        }
        for stage in 0..<4 {
            let name = "music-stage-\(stage + 1)"
            if let buffer = loadBuffer(named: name) {
                musicBuffers[stage] = buffer
            } else {
                logger.error("Unable to preload music \(name, privacy: .public)")
            }
        }
        configureIfNeeded(
            effectFormat: effectBuffers.values.first?.format,
            musicFormat: musicBuffers.values.first?.format
        )
        prepareHaptics()
        isPrepared = true
    }

    func play(_ sound: GameSound) {
        guard UserDefaults.standard.object(forKey: "soundEffects") as? Bool ?? true,
              isPrepared,
              let buffer = effectBuffers[sound]
        else { return }

        let signpost = GameplaySignposts.begin("AudioScheduling")
        defer { GameplaySignposts.end("AudioScheduling", signpost) }
        let node = effects[nextEffectNode]
        nextEffectNode = (nextEffectNode + 1) % effects.count
        node.stop()
        node.scheduleBuffer(buffer, at: nil)
        node.play()

        if sound == .correct || sound == .explosion || sound == .finalExplosion {
            playHaptic(intensity: sound == .finalExplosion ? 0.9 : 0.55, sharpness: 0.7, fallback: .success)
        } else if sound == .miss || sound == .timeout || sound == .skip {
            playHaptic(intensity: 0.3, sharpness: 0.35, fallback: nil)
        }
    }

    func startMusic(stage: Int) {
        guard UserDefaults.standard.object(forKey: "musicEnabled") as? Bool ?? true else {
            stopMusic()
            return
        }
        let boundedStage = min(max(stage, 0), 3)
        guard isPrepared, let buffer = musicBuffers[boundedStage] else { return }
        if activeStage == boundedStage, music.isPlaying { return }

        let signpost = GameplaySignposts.begin("MusicScheduling")
        defer { GameplaySignposts.end("MusicScheduling", signpost) }
        music.stop()
        let storedVolume = UserDefaults.standard.object(forKey: "musicVolume") == nil
            ? 0.45
            : UserDefaults.standard.double(forKey: "musicVolume")
        music.volume = Float(storedVolume)
        music.scheduleBuffer(buffer, at: nil, options: .loops)
        music.play()
        activeStage = boundedStage
    }

    func stopMusic() {
        music.stop()
        activeStage = nil
    }

    func pause() {
        isPaused = true
        wasMusicPlayingBeforePause = music.isPlaying
        music.pause()
        effects.forEach { $0.pause() }
    }

    func resume() {
        isPaused = false
        guard configured else { return }
        do {
            try engine.start()
        } catch {
            logger.error("Unable to resume audio engine: \(error.localizedDescription, privacy: .public)")
        }
        let musicEnabled = UserDefaults.standard.object(forKey: "musicEnabled") as? Bool ?? true
        if musicEnabled, wasMusicPlayingBeforePause, activeStage != nil, !music.isPlaying {
            music.play()
        }
        wasMusicPlayingBeforePause = false
    }

    private func configureIfNeeded(effectFormat: AVAudioFormat?, musicFormat: AVAudioFormat?) {
        guard !configured else { return }
        effects.forEach {
            engine.attach($0)
            engine.connect($0, to: engine.mainMixerNode, format: effectFormat)
        }
        engine.attach(music)
        engine.connect(music, to: engine.mainMixerNode, format: musicFormat)
        try? AVAudioSession.sharedInstance().setCategory(.ambient, options: [.mixWithOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
        try? engine.start()
        configured = true
    }

    private func recoverAfterConfigurationChange() {
        guard configured, !isPaused else { return }
        do {
            if !engine.isRunning {
                try engine.start()
            }
            let stage = activeStage
            activeStage = nil
            if let stage {
                startMusic(stage: stage)
            }
        } catch {
            logger.error("Unable to recover audio engine: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func loadBuffer(named name: String) -> AVAudioPCMBuffer? {
        let url = Bundle.main.url(forResource: name, withExtension: "wav", subdirectory: "Audio")
            ?? Bundle.main.url(forResource: name, withExtension: "wav")
        guard let url,
              let file = try? AVAudioFile(forReading: url),
              let buffer = AVAudioPCMBuffer(
                  pcmFormat: file.processingFormat,
                  frameCapacity: AVAudioFrameCount(file.length)
              )
        else { return nil }
        do {
            try file.read(into: buffer)
            return buffer
        } catch {
            logger.error("Unable to decode \(name, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    private func prepareHaptics() {
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return }
        do {
            let hapticEngine = try CHHapticEngine()
            hapticEngine.isAutoShutdownEnabled = false
            hapticEngine.resetHandler = { [weak hapticEngine] in try? hapticEngine?.start() }
            hapticEngine.stoppedHandler = { _ in }
            try hapticEngine.start()
            self.hapticEngine = hapticEngine
        } catch {
            logger.error("Unable to prepare haptics: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func playHaptic(
        intensity: Float,
        sharpness: Float,
        fallback: UINotificationFeedbackGenerator.FeedbackType?
    ) {
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else {
            if let fallback { UINotificationFeedbackGenerator().notificationOccurred(fallback) }
            else { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
            return
        }
        do {
            if hapticEngine == nil { prepareHaptics() }
            try hapticEngine?.start()
            let event = CHHapticEvent(
                eventType: .hapticTransient,
                parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: intensity),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: sharpness),
                ],
                relativeTime: 0
            )
            try hapticEngine?
                .makePlayer(with: CHHapticPattern(events: [event], parameters: []))
                .start(atTime: 0)
        } catch {
            if let fallback { UINotificationFeedbackGenerator().notificationOccurred(fallback) }
        }
    }
}
