#!/usr/bin/env swift

import Foundation

private let sampleRate = 44_100

private struct AudioDefinition {
    let filename: String
    let tones: [(frequency: Double, duration: Double)]
    let gain: Double
}

private let effects: [AudioDefinition] = [
    .init(filename: "sfx-menu.wav", tones: [(430, 0.07)], gain: 0.16),
    .init(filename: "sfx-warning.wav", tones: [(880, 0.08)], gain: 0.16),
    .init(filename: "sfx-appear.wav", tones: [(180, 0.12), (260, 0.12)], gain: 0.16),
    .init(filename: "sfx-charge.wav", tones: [(280, 0.09), (360, 0.09), (460, 0.11)], gain: 0.16),
    .init(filename: "sfx-correct.wav", tones: [(660, 0.07), (880, 0.09), (1_100, 0.11)], gain: 0.16),
    .init(filename: "sfx-miss.wav", tones: [(260, 0.10), (210, 0.13), (330, 0.08)], gain: 0.16),
    .init(filename: "sfx-timeout.wav", tones: [(260, 0.12), (190, 0.16)], gain: 0.16),
    .init(filename: "sfx-skip.wav", tones: [(520, 0.08), (410, 0.10), (590, 0.08)], gain: 0.16),
    .init(filename: "sfx-explosion.wav", tones: [(130, 0.14), (90, 0.20), (520, 0.08)], gain: 0.16),
    .init(filename: "sfx-final-explosion.wav", tones: [(92, 0.35), (74, 0.42), (54, 0.56), (34, 0.82)], gain: 0.16),
]

private let roots: [Double] = [220, 164.81, 196, 146.83]
private let music: [AudioDefinition] = roots.enumerated().map { index, root in
    let notes = [root, root * 1.25, root * 1.5, root * 2, root * 1.5, root * 1.25, root * 1.125, root]
    return .init(
        filename: "music-stage-\(index + 1).wav",
        tones: notes.map { ($0, 0.24) },
        gain: 0.055
    )
}

private func appendLittleEndian<T: FixedWidthInteger>(_ value: T, to data: inout Data) {
    var littleEndian = value.littleEndian
    withUnsafeBytes(of: &littleEndian) { data.append(contentsOf: $0) }
}

private func render(_ definition: AudioDefinition) -> Data {
    var samples: [Int16] = []
    samples.reserveCapacity(definition.tones.reduce(0) { $0 + Int($1.duration * Double(sampleRate)) })
    for tone in definition.tones {
        let count = Int(tone.duration * Double(sampleRate))
        for index in 0..<count {
            let envelope = min(Double(index) / 500, Double(count - index) / 800, 1)
            let value = definition.gain * envelope
                * sin(2 * .pi * tone.frequency * Double(index) / Double(sampleRate))
            samples.append(Int16(max(-1, min(value, 1)) * Double(Int16.max)))
        }
    }

    let byteCount = UInt32(samples.count * MemoryLayout<Int16>.size)
    var data = Data()
    data.append(contentsOf: Array("RIFF".utf8))
    appendLittleEndian(UInt32(36) + byteCount, to: &data)
    data.append(contentsOf: Array("WAVEfmt ".utf8))
    appendLittleEndian(UInt32(16), to: &data)
    appendLittleEndian(UInt16(1), to: &data)
    appendLittleEndian(UInt16(1), to: &data)
    appendLittleEndian(UInt32(sampleRate), to: &data)
    appendLittleEndian(UInt32(sampleRate * MemoryLayout<Int16>.size), to: &data)
    appendLittleEndian(UInt16(MemoryLayout<Int16>.size), to: &data)
    appendLittleEndian(UInt16(16), to: &data)
    data.append(contentsOf: Array("data".utf8))
    appendLittleEndian(byteCount, to: &data)
    for sample in samples { appendLittleEndian(sample, to: &data) }
    return data
}

let scriptURL = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
let repositoryRoot = scriptURL.deletingLastPathComponent().deletingLastPathComponent()
let outputDirectory = repositoryRoot.appendingPathComponent("AnyDeGo/Audio", isDirectory: true)
try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)

for definition in effects + music {
    try render(definition).write(to: outputDirectory.appendingPathComponent(definition.filename), options: .atomic)
}

print("Generated \(effects.count + music.count) original audio assets in \(outputDirectory.path)")
