import Accelerate

/// Uses the computer audio already in the recording as a reference for acoustic speaker leakage.
/// No signal is sent to an output device. Without a matching delayed waveform the mic passes through.
struct SpeakerEcho {
    private static let historySize = 9_600   // 200 ms at 48 kHz
    private var history = [Float](repeating: 0, count: historySize)
    private var lockedDelay: Int?
    private var candidate: (delay: Int, gain: Float)?
    private var filter = [Float](repeating: 0, count: 48)

    /// The two buffers start at the same host timestamp. Return just the near-end microphone signal.
    mutating func clean(_ mic: [Float], reference: [Float]) -> [Float] {
        let past = Self.historySize
        let signal = history + reference
        history = Array(signal.suffix(past))
        let count = mic.count
        guard count >= 240, count == reference.count else { return mic }
        let energy = vDSP.sumOfSquares(mic)
        guard energy > Float(count) * 1e-9 else { return mic }

        func match(_ delay: Int) -> (score: Float, gain: Float) {
            signal.withUnsafeBufferPointer { signal in
                let start = signal.baseAddress! + past - delay
                var dot: Float = 0, power: Float = 0
                vDSP_dotpr(start, 1, mic, 1, &dot, vDSP_Length(count))
                vDSP_svesq(start, 1, &power, vDSP_Length(count))
                guard power > Float(count) * 1e-9 else { return (0, 0) }
                return (abs(dot) / sqrt(power * energy), dot / power)
            }
        }

        var delay = lockedDelay ?? 0
        var agreement = match(delay)
        // Reacquire after a route or latency change. The coarse search averages groups of eight
        // samples, then checks the winning neighbourhood at the original microphone sample rate.
        if lockedDelay == nil || agreement.score < 0.42 {
            let rough = Self.coarseDelay(mic, signal)
            var best = (score: Float(0), gain: Float(0)), bestDelay = rough
            for lag in max(0, rough - 8)...min(past - filter.count, rough + 8) {
                let result = match(lag)
                if result.score > best.score { best = result; bestDelay = lag }
            }
            if best.score >= 0.54, abs(best.gain) <= 2.5 {
                if let previous = candidate, abs(previous.delay - bestDelay) <= 4, previous.gain * best.gain > 0 {
                    delay = bestDelay
                    if lockedDelay != delay {
                        filter = [Float](repeating: 0, count: filter.count)
                        filter[filter.count - 1 - min(8, delay)] = best.gain
                    }
                    lockedDelay = delay
                    agreement = best
                }
                candidate = (bestDelay, best.gain)
            } else { candidate = nil }
        }
        guard lockedDelay != nil, agreement.score >= 0.14 else { return mic }

        // A short adaptive impulse response accounts for speaker coloration and early reflections.
        // Freeze its coefficients during double-talk. Subtract the learned echo from the microphone,
        // then the caller adds the untouched stereo computer sound once.
        let taps = filter.count
        let clean: [Float] = signal.withUnsafeBufferPointer { source in
            let lead = min(8, delay)
            let base = source.baseAddress! + past - delay + lead - taps + 1
            var predicted = [Float](repeating: 0, count: count)
            vDSP_conv(base, 1, filter, 1, &predicted, 1, vDSP_Length(count), vDSP_Length(taps))
            var residual = vDSP.subtract(mic, predicted)
            var residualPower = vDSP.sumOfSquares(residual)
            // The delay can stay the same while a volume or route change invalidates the old gain.
            // Refit only when the delayed computer signal alone explains most of this microphone block.
            if agreement.score > 0.87, abs(agreement.gain) <= 2.5,
               residualPower > energy * (1.1 - agreement.score * agreement.score) {
                filter = [Float](repeating: 0, count: taps)
                filter[taps - 1 - lead] = agreement.gain
                var gain = agreement.gain
                vDSP_vsmul(source.baseAddress! + past - delay, 1, &gain, &predicted, 1, vDSP_Length(count))
                residual = vDSP.subtract(mic, predicted)
                residualPower = vDSP.sumOfSquares(residual)
            }
            // A changed route can produce an old prediction that increases the mic energy.
            guard residualPower <= energy else { return mic }
            // Adapt on far-end-dominated blocks, applying the result to the next block only.
            // Independent speech must not teach the filter to subtract the local talker.
            if agreement.score > 0.72, residualPower < 0.09 * energy {
                filter.withUnsafeMutableBufferPointer { weights in
                    for i in 0..<count {
                        var prediction: Float = 0, power: Float = 0
                        vDSP_dotpr(base + i, 1, weights.baseAddress!, 1, &prediction, vDSP_Length(taps))
                        vDSP_svesq(base + i, 1, &power, vDSP_Length(taps))
                        var step = 0.08 * (mic[i] - prediction) / (power + 0.0001)
                        vDSP_vsma(base + i, 1, &step, weights.baseAddress!, 1, weights.baseAddress!, 1, vDSP_Length(taps))
                    }
                }
            }
            return residual
        }
        return clean
    }

    private static func coarseDelay(_ mic: [Float], _ signal: [Float]) -> Int {
        let stride = 8
        func downsample(_ samples: [Float]) -> [Float] {
            var result = [Float](repeating: 0, count: samples.count / stride)
            let kernel = [Float](repeating: 1 / Float(stride), count: stride)
            vDSP_desamp(samples, vDSP_Stride(stride), kernel, &result, vDSP_Length(result.count), vDSP_Length(stride))
            return result
        }
        let voice = downsample(mic), ref = downsample(signal)
        let offsets = historySize / stride + 1
        var dots = [Float](repeating: 0, count: offsets)
        vDSP_conv(ref, 1, voice, 1, &dots, 1, vDSP_Length(offsets), vDSP_Length(voice.count))
        var power = ref.prefix(voice.count).reduce(Float(0)) { $0 + $1 * $1 }
        var best: Float = 0, position = offsets - 1
        for i in 0..<offsets {
            let score = dots[i] * dots[i] / max(power, 0.000001)
            if score > best { best = score; position = i }
            if i + 1 < offsets {
                let next = ref[i + voice.count]
                power += next * next - ref[i] * ref[i]
            }
        }
        return min(historySize - 48, (offsets - 1 - position) * stride)
    }
}
