import AVFoundation
import CoreHaptics
import UIKit

enum GameSound: Sendable { case menu, warning, appear, charge, correct, miss, timeout, skip, explosion, finalExplosion }

@MainActor
final class AudioController {
    static let shared = AudioController()
    private let engine = AVAudioEngine()
    private let effects = AVAudioPlayerNode()
    private let music = AVAudioPlayerNode()
    private let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
    private var configured = false
    private var activeStage: Int?
    private var wasMusicPlayingBeforePause = false
    private var hapticEngine: CHHapticEngine?

    private init() {}

    func play(_ sound: GameSound) {
        guard UserDefaults.standard.object(forKey: "soundEffects") as? Bool ?? true else { return }
        configureIfNeeded()
        let tones: [(Double, Double)] = switch sound {
        case .menu: [(430, 0.07)]
        case .warning: [(880, 0.08)]
        case .appear: [(180, 0.12), (260, 0.12)]
        case .charge: [(280, 0.09), (360, 0.09), (460, 0.11)]
        case .correct: [(660, 0.07), (880, 0.09), (1_100, 0.11)]
        case .miss: [(260, 0.10), (210, 0.13), (330, 0.08)]
        case .timeout: [(260, 0.12), (190, 0.16)]
        case .skip: [(520, 0.08), (410, 0.10), (590, 0.08)]
        case .explosion: [(130, 0.14), (90, 0.20), (520, 0.08)]
        case .finalExplosion: [(92, 0.35), (74, 0.42), (54, 0.56), (34, 0.82)]
        }
        effects.scheduleBuffer(buffer(tones: tones), at: nil)
        if !effects.isPlaying { effects.play() }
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
        if activeStage == stage, music.isPlaying { return }
        configureIfNeeded(); music.stop()
        let storedVolume = UserDefaults.standard.object(forKey: "musicVolume") == nil ? 0.45 : UserDefaults.standard.double(forKey: "musicVolume")
        music.volume = Float(storedVolume)
        let roots: [Double] = [220, 164.81, 196, 146.83]
        let root = roots[min(max(stage, 0), roots.count - 1)]
        let notes = [root, root * 1.25, root * 1.5, root * 2, root * 1.5, root * 1.25, root * 1.125, root]
        music.scheduleBuffer(buffer(tones: notes.map { ($0, 0.24) }, gain: 0.055), at: nil, options: .loops)
        music.play(); activeStage = stage
    }

    func stopMusic() { music.stop(); activeStage = nil }
    func pause() {
        wasMusicPlayingBeforePause = music.isPlaying
        music.pause()
        effects.pause()
    }

    func resume() {
        guard configured else { return }
        try? engine.start()
        let musicEnabled = UserDefaults.standard.object(forKey: "musicEnabled") as? Bool ?? true
        if musicEnabled, wasMusicPlayingBeforePause, activeStage != nil, !music.isPlaying { music.play() }
        wasMusicPlayingBeforePause = false
    }

    private func configureIfNeeded() {
        guard !configured else { return }
        engine.attach(effects); engine.attach(music)
        engine.connect(effects, to: engine.mainMixerNode, format: format)
        engine.connect(music, to: engine.mainMixerNode, format: format)
        try? AVAudioSession.sharedInstance().setCategory(.ambient, options: [.mixWithOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
        try? engine.start(); configured = true
    }

    private func buffer(tones: [(Double, Double)], gain: Float = 0.16) -> AVAudioPCMBuffer {
        let frames = tones.reduce(0) { $0 + Int($1.1 * format.sampleRate) }
        let result = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames))!
        result.frameLength = result.frameCapacity
        guard let samples = result.floatChannelData?[0] else { return result }
        var cursor = 0
        for (frequency, duration) in tones {
            let count = Int(duration * format.sampleRate)
            for index in 0..<count {
                let envelope = min(Double(index) / 500, Double(count - index) / 800, 1)
                samples[cursor + index] = gain * Float(envelope * sin(2 * .pi * frequency * Double(index) / format.sampleRate))
            }
            cursor += count
        }
        return result
    }

    private func playHaptic(intensity: Float, sharpness: Float, fallback: UINotificationFeedbackGenerator.FeedbackType?) {
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else {
            if let fallback { UINotificationFeedbackGenerator().notificationOccurred(fallback) }
            else { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
            return
        }
        do {
            if hapticEngine == nil { hapticEngine = try CHHapticEngine() }
            try hapticEngine?.start()
            let event = CHHapticEvent(
                eventType: .hapticTransient,
                parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: intensity),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: sharpness),
                ],
                relativeTime: 0
            )
            try hapticEngine?.makePlayer(with: CHHapticPattern(events: [event], parameters: [])).start(atTime: 0)
        } catch {
            if let fallback { UINotificationFeedbackGenerator().notificationOccurred(fallback) }
        }
    }
}
