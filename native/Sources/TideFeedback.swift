import AppKit
import Foundation

@MainActor
enum TideFeedback {
    enum SoundKind: Hashable { case refill, low, click }

    private static var sounds: [SoundKind: NSSound] = [:]

    static func haptic(_ pattern: NSHapticFeedbackManager.FeedbackPattern = .alignment, enabled: Bool) {
        guard enabled else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
    }

    static func playSound(_ kind: SoundKind, enabled: Bool, force: Bool = false) {
        guard enabled || force, Bundle.main.bundleIdentifier != nil else { return }
        guard let sound = sounds[kind] ?? NSSound(data: waveform(for: kind)) else { return }
        sounds[kind] = sound
        if sound.isPlaying { sound.stop() }
        sound.play()
    }

    private static func waveform(for kind: SoundKind) -> Data {
        let duration: Double
        let startFrequency: Double
        let endFrequency: Double
        let gain: Double
        switch kind {
        case .refill: (duration, startFrequency, endFrequency, gain) = (0.18, 520, 980, 0.13)
        case .low: (duration, startFrequency, endFrequency, gain) = (0.22, 390, 240, 0.11)
        case .click: (duration, startFrequency, endFrequency, gain) = (0.045, 940, 560, 0.12)
        }

        let sampleRate = 22_050
        let sampleCount = Int(Double(sampleRate) * duration)
        let byteCount = UInt32(sampleCount * MemoryLayout<Int16>.size)
        var data = Data("RIFF".utf8)
        func append<T: FixedWidthInteger>(_ value: T) {
            var littleEndian = value.littleEndian
            withUnsafeBytes(of: &littleEndian) { data.append(contentsOf: $0) }
        }
        append(UInt32(36) + byteCount)
        data.append(contentsOf: "WAVEfmt ".utf8)
        append(UInt32(16))
        append(UInt16(1)) // PCM
        append(UInt16(1)) // Mono
        append(UInt32(sampleRate))
        append(UInt32(sampleRate * 2))
        append(UInt16(2))
        append(UInt16(16))
        data.append(contentsOf: "data".utf8)
        append(byteCount)

        for index in 0..<sampleCount {
            let time = Double(index) / Double(sampleRate)
            let progress = time / duration
            let envelope = min(time / 0.005, 1) * pow(1 - progress, 2)
            let cycles = time * (startFrequency + (endFrequency - startFrequency) * progress / 2)
            append(Int16(Double(Int16.max) * gain * envelope * sin(2 * .pi * cycles)))
        }
        return data
    }
}
