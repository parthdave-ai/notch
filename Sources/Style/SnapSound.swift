import AppKit

/// A soft mallet stroke leads into a second, pitched landing. Both voices are mixed equally into mono.
enum SnapSound {
    private struct Phrase {
        let startHz: Double
        let landHz: Double
        let length: Double
        let landingTime: Double
        let pan: Double

        init(_ startHz: Double, _ landHz: Double, length: Double, landing: Double, pan: Double = 0) {
            self.startHz = startHz
            self.landHz = landHz
            self.length = length
            landingTime = landing
            self.pan = pan
        }
    }

    private static func phrase(for place: Place) -> Phrase {
        // The landing notes belong to D major. Left and right differ in pitch as well as stereo position.
        switch place {
        case .left:     Phrase(370, 392, length: 0.132, landing: 0.029, pan: -0.62)
        case .right:    Phrase(415, 440, length: 0.132, landing: 0.029, pan: 0.62)
        case .topLeft:  Phrase(392, 587, length: 0.165, landing: 0.048, pan: -0.62)
        case .topRight: Phrase(440, 659, length: 0.165, landing: 0.048, pan: 0.62)
        case .lowLeft:  Phrase(440, 294, length: 0.158, landing: 0.043, pan: -0.62)
        case .lowRight: Phrase(494, 330, length: 0.158, landing: 0.043, pan: 0.62)
        case .fill:     Phrase(370, 494, length: 0.170, landing: 0.052)
        case .full:     Phrase(392, 587, length: 0.210, landing: 0.065)
        case .minimize: Phrase(440, 220, length: 0.168, landing: 0.060)
        case .close:    Phrase(330, 247, length: 0.095, landing: 0.022)
        }
    }

    static func wave(for place: Place) -> Data {
        let phrase = phrase(for: place)
        let rate = Double(PCM16.sampleRate)
        let count = Int((rate * phrase.length).rounded())
        let dark = place == .close || place == .minimize
        let landLeft = sqrt((1 - phrase.pan) / 2), landRight = sqrt((1 + phrase.pan) / 2)
        var leadPhase = 0.0
        var samples = [Int16]()
        samples.reserveCapacity(count * 2)

        for frame in 0..<count {
            let time = Double(frame) / rate
            let glide = min(1, time / phrase.landingTime)
            let leadEnvelope = min(1, time / 0.006) * exp(-time / 0.035)
            let lead = 0.14 * sin(leadPhase) * leadEnvelope
            leadPhase += (2 * .pi / rate) * (phrase.startHz + 0.45 * glide * (phrase.landHz - phrase.startHz))

            let age = max(0, time - phrase.landingTime)
            let phase = 2 * .pi * phrase.landHz * age
            let body = sin(phase) + (dark ? 0.06 : 0.24) * exp(-age / 0.025) * sin(2.01 * phase)
            let harmony = place == .full ? 0.32 * sin(1.5 * phase) : 0
            let landing = 0.18 * (body + harmony) * min(1, age / 0.004) * exp(-age / (dark ? 0.032 : 0.049))
            // Keep the attack centered and let the pitched landing carry the direction. Taper the last 12 ms to zero.
            let tail = min(1, Double(count - 1 - frame) / (rate * 0.012)) * Double(Int16.max)
            samples.append(Int16((lead / sqrt(2) + landing * landLeft) * tail))
            samples.append(Int16((lead / sqrt(2) + landing * landRight) * tail))
        }
        return PCM16.wave(samples, channels: 2)
    }

    private static let clips = Dictionary(uniqueKeysWithValues: Place.allCases.map { ($0, NSSound(data: wave(for: $0))) })
    @MainActor private static var playing: NSSound?

    static func prepare() { _ = clips }

    @MainActor static func play(_ place: Place) {
        guard Sound.effectsAllowed, let clip = clips[place] ?? nil else { return }
        playing?.stop()
        playing = clip
        clip.play()
    }
}
