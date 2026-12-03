import AVFoundation
import XCTest
@testable import Logic

final class CallAudioTests: XCTestCase {
    func testDelayedSpeakerLeakAndDoubleTalk() {
        let block = 1536, count = block * 54
        var seed: UInt32 = 17, previous: Float = 0
        let far: [Float] = (0..<count).map { _ in
            seed = seed &* 1664525 &+ 1013904223
            previous = previous * 0.86 + (Float(seed) / Float(UInt32.max) - 0.5) * 0.18
            return previous
        }
        for delay in [503, 2717, 7303] {
            var echo = SpeakerEcho(), residual = 0.0, original = 0.0, doubleTalk = 0.0, voice = 0.0
            for offset in stride(from: 0, to: count, by: block) {
                let range = offset..<(offset + block)
                let near = range.map { i in offset >= block * 27 ? Float(0.07 * sin(Double(i) * 0.061)) : 0 }
                let leak: [Float] = range.map { i in
                    guard i >= delay + 4 else { return 0 }
                    return 0.65 * far[i - delay] + 0.17 * far[i - delay - 4]
                }
                let mic = zip(near, leak).map(+)
                let clean = echo.clean(mic, reference: Array(far[range]))
                if offset >= block * 12 {
                    for i in 0..<block {
                        let error = Double(clean[i] - near[i])
                        if offset < block * 27 { residual += error * error; original += Double(leak[i] * leak[i]) }
                        else { doubleTalk += error * error; voice += Double(near[i] * near[i]) }
                    }
                }
            }
            XCTAssertLessThan(residual / original, 0.017, "Speaker leakage at delay \(delay)")
            XCTAssertLessThan(doubleTalk / voice, 0.022, "Independent voice during simultaneous speech at delay \(delay)")
        }
    }

    func testEchoReacquiresGainWhenTheReferencePolarityChanges() {
        var echo = SpeakerEcho(), seed: UInt32 = 203
        var history = [Float](repeating: 0, count: 1400)
        for block in 0..<42 {
            let far: [Float] = (0..<1536).map { _ in
                seed = seed &* 1664525 &+ 1013904223
                return (Float(seed) / Float(UInt32.max) - 0.5) * 0.5
            }
            let combined = history + far
            history = Array(combined.suffix(1400))
            let gain: Float = block < 16 ? -0.47 : 0.74
            let mic = combined.prefix(1536).map { $0 * gain }
            let clean = echo.clean(mic, reference: far)
            if block > 20 {
                let residual = clean.reduce(Float(0)) { $0 + $1 * $1 }
                let before = mic.reduce(Float(0)) { $0 + $1 * $1 }
                XCTAssertLessThan(residual, before * 0.01)
            }
        }
    }

    func testIndependentHeadphoneMicrophonePassesThrough() {
        var filter = SpeakerEcho()
        for block in 0..<18 {
            let range = (block * 1536)..<((block + 1) * 1536)
            let mic = range.map { Float(0.2 * sin(Double($0) * 0.143)) }
            let mac = range.map { Float(0.3 * sin(Double($0) * 0.043)) }
            XCTAssertEqual(filter.clean(mic, reference: mac), mic)
        }
    }

    func testTimestampGapsPartialTailAndResume() throws {
        let mixer = CallAudio()
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 1, interleaved: true)!
        let start = CMTime(value: 3500, timescale: 1)
        var output = [Float](), times = [CMTime]()
        func collect(_ sample: CMSampleBuffer) throws {
            times.append(sample.presentationTimeStamp)
            let data = try XCTUnwrap(sample.dataBuffer)
            var values = [Float](repeating: 0, count: data.dataLength / 4)
            let result = values.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(data, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!) }
            XCTAssertEqual(result, noErr)
            output.append(contentsOf: stride(from: 0, to: values.count, by: 2).map { values[$0] })
        }
        mixer.start(at: start)
        func add(_ samples: [Float], offset: Int64, mic: Bool) throws {
            try mixer.append(CallAudio.sample(samples, format: format, at: start + CMTime(value: offset, timescale: 48_000)), microphone: mic, emit: collect)
        }
        // Delayed mic callback, clipped pre-start packet, no second callback from system audio.
        try add([Float](repeating: 0.2, count: 2370), offset: -70, mic: false)
        try add([Float](repeating: 0.1, count: 21_000), offset: 500, mic: true)
        try mixer.finish(at: start + CMTime(value: 21_143, timescale: 48_000), emit: collect)
        XCTAssertEqual(times.first, start)
        XCTAssertEqual(output.count, 21_143)
        XCTAssertEqual(output[120], 0.2, accuracy: 0.001)
        XCTAssertEqual(output[800], 0.3, accuracy: 0.001)
        XCTAssertEqual(output.last!, 0.1, accuracy: 0.001)
        output = []; times = []
        let resume = start + CMTime(value: 10, timescale: 1)
        mixer.start(at: resume)
        try add([Float](repeating: 0.3, count: 300), offset: 480_000, mic: true)
        try mixer.finish(at: resume + CMTime(value: 300, timescale: 48_000), emit: collect)
        XCTAssertEqual(times, [resume])
        XCTAssertEqual(output.count, 300)
        XCTAssertTrue(output.allSatisfy { $0 == 0.3 })
    }
}
