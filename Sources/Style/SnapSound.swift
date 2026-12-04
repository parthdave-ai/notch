import AppKit

/// A short contact transient and a damped resonant body, rendered once for each placement.
enum SnapSound {
    private struct Stroke {
        let pitch: Double
        let sweep: Double       // end pitch as a fraction of the starting pitch
        let decay: Double       // time for the body to fall to 1/e of its initial amplitude
        let length: Double
        let brightness: Double
        let pan: Double

        init(_ pitch: Double, to sweep: Double, decay: Double, length: Double, brightness: Double, pan: Double = 0) {
            self.pitch = pitch
            self.sweep = sweep
            self.decay = decay
            self.length = length
            self.brightness = brightness
            self.pan = pan
        }
    }

    private static func stroke(for place: Place) -> Stroke {
        switch place {
        case .left:     Stroke(570, to: 0.96, decay: 0.011, length: 0.062, brightness: 0.30, pan: -0.40)
        case .right:    Stroke(640, to: 0.96, decay: 0.011, length: 0.062, brightness: 0.30, pan: 0.40)
        case .topLeft:  Stroke(630, to: 1.22, decay: 0.016, length: 0.080, brightness: 0.35, pan: -0.40)
        case .topRight: Stroke(700, to: 1.22, decay: 0.016, length: 0.080, brightness: 0.35, pan: 0.40)
        case .lowLeft:  Stroke(505, to: 0.80, decay: 0.014, length: 0.072, brightness: 0.24, pan: -0.40)
        case .lowRight: Stroke(565, to: 0.80, decay: 0.014, length: 0.072, brightness: 0.24, pan: 0.40)
        case .fill:     Stroke(460, to: 0.94, decay: 0.018, length: 0.088, brightness: 0.27)
        case .full:     Stroke(620, to: 1.14, decay: 0.026, length: 0.125, brightness: 0.22)
        case .minimize: Stroke(660, to: 0.55, decay: 0.021, length: 0.105, brightness: 0.18)
        case .close:    Stroke(415, to: 0.82, decay: 0.008, length: 0.047, brightness: 0.20)
        }
    }

    static func wave(for place: Place) -> Data {
        let stroke = stroke(for: place)
        let rate = Double(PCM16.sampleRate), count = Int((rate * stroke.length).rounded())
        let left = sqrt((1 - stroke.pan) / 2), right = sqrt((1 + stroke.pan) / 2)
        var phase = 0.0, fastNoise = 0.0, slowNoise = 0.0
        var seed: UInt32 = 0x4e6f7463
        var samples = [Int16]()
        samples.reserveCapacity(count * 2)

        for frame in 0..<count {
            let time = Double(frame) / rate
            let progress = 1 - exp(-time / 0.020)
            phase += 2 * .pi * stroke.pitch * (1 + (stroke.sweep - 1) * progress) / rate

            // A brief band-limited noise strike gives the click texture on both speakers and headphones.
            seed = 1_664_525 &* seed &+ 1_013_904_223
            let noise = Double(seed) / Double(UInt32.max) * 2 - 1
            fastNoise += 0.32 * (noise - fastNoise)
            slowNoise += 0.10 * (noise - slowNoise)
            let contact = 0.12 * (fastNoise - slowNoise) * exp(-time / 0.003)
            let body = sin(phase) * exp(-time / stroke.decay)
            let overtone = stroke.brightness * sin(phase * 2.72) * exp(-time / (stroke.decay * 0.48))
            // The green button has a slightly longer, open resonance. Close ends with a dry, muted tap.
            let ring = place == .full ? 0.27 * sin(phase * 1.50) * exp(-time / 0.038) : 0
            let attack = 1 - exp(-time / 0.0016)
            let tail = min(1, Double(count - 1 - frame) / (rate * 0.006))
            let value = (0.17 * (body + overtone + ring) + contact) * attack * tail * Double(Int16.max)
            samples.append(Int16(value * left))
            samples.append(Int16(value * right))
        }
        return PCM16.wave(samples, channels: 2)
    }

    private static let clips = Dictionary(uniqueKeysWithValues: Place.allCases.map { ($0, NSSound(data: wave(for: $0))) })
    static func prepare() { _ = clips }

    @MainActor static func play(_ place: Place) {
        guard Sound.effectsAllowed, let clip = clips[place] ?? nil, !clip.isPlaying else { return }
        clip.play()   // let a previous cue's short tail reach silence naturally
    }
}
