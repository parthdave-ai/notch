import ScreenCaptureKit
import AVFoundation

/// Feed known, independently identifiable voices through the real recorder and decode its published MP4.
enum CallRecordingFixtures {
    static func verify(in folder: URL, preset: RecordingQuality, mic: Bool, sound: Bool, switchInputs: Bool = false) async throws {
        let recorder = Recorder()
        let types = recorder.configureInputs(width: 96, height: 64, preset: preset, fps: 30, mic: mic, sound: sound)
        guard types.contains(.microphone) == mic, types.contains(.audio) == sound else { throw CheckFailure("Missing capture output") }
        let file = folder.appending(path: UUID().uuidString + ".mp4")
        let start = CMClockGetTime(CMClockGetHostTimeClock()) - CMTime(value: 2, timescale: 1)
        try await recorder.start(to: file, at: start)
        recorder.receive(try picture(at: start), .screen)
        let stereo = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 2, interleaved: true)!
        let headsetRate = switchInputs ? 16_000 : 44_100
        let headset = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(headsetRate), channels: 1, interleaved: true)!
        let internalMic = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 1, interleaved: true)!
        var route = MicrophoneRoute()
        let origin = ContinuousClock.now
        let connected = RecordingMicrophone(defaultID: "headset", availableIDs: ["headset", "mac"], activeIDs: ["headset"],
                                             unknownActivity: false, unidentifiedInput: false, builtInID: "mac")
        var attempt: MicrophoneRoute.Attempt?
        // Different device rates and callback order; the mic arrives 10 ms after the earliest Mac buffer.
        for block in 0..<95 {
            let time = start + CMTime(value: Int64(block), timescale: 50)
            let fallback = switchInputs && (25..<65).contains(block)
            let mono = fallback ? internalMic : headset
            let count = Int(mono.sampleRate) / 50
            let frequency = fallback ? 1453.0 : 1141.0
            let voice: [Float] = (0..<count).map { sample in
                let phase = Double(block * count + sample) / mono.sampleRate
                return Float(0.14 * sin(2 * Double.pi * frequency * phase))
            }
            var music = [Float]()
            for sample in 0..<960 {
                let phase = 2 * Double.pi * Double(block * 960 + sample) / 48_000
                music.append(Float(0.18 * sin(phase * 389)))
                music.append(Float(0.18 * sin(phase * 673)))
            }
            func microphone() throws {
                guard mic else { return }
                var newName: String?
                if switchInputs {
                    let now = origin + .milliseconds(20 * block)
                    if block == 25 {
                        let none = RecordingMicrophone(defaultID: "headset", availableIDs: [], activeIDs: ["headset"],
                                                       unknownActivity: false, unidentifiedInput: false)
                        _ = route.reconcile(none, at: now)
                    }
                    if (25..<45).contains(block) { return } // longer than the mixer's jitter window
                    let state = fallback ? RecordingMicrophone(defaultID: "headset", availableIDs: ["mac"], activeIDs: ["headset"],
                                                               unknownActivity: false, unidentifiedInput: false, builtInID: "mac") : connected
                    if let next = route.reconcile(state, at: now) { attempt = next; newName = next.id }
                    guard let attempt, route.accept(attempt, at: now), attempt.id == (fallback ? "mac" : "headset")
                    else { throw CheckFailure("The replacement microphone never took over") }
                }
                recorder.receive(try CallAudio.sample(voice, format: mono, at: time + CMTime(value: 1, timescale: 100)),
                                 .microphone, newInput: newName)
            }
            if !block.isMultiple(of: 2) { try microphone() }
            if sound { recorder.receive(try CallAudio.sample(music, format: stereo, at: time), .audio) }
            if block.isMultiple(of: 2) { try microphone() }
            if block.isMultiple(of: 8) { try await Task.sleep(for: .milliseconds(1)) }
        }
        guard let saved = try await recorder.stop() else { throw CheckFailure("No finished call recording") }
        let asset = AVURLAsset(url: saved)
        let audible = try await asset.loadTracks(withMediaType: .audio)
        guard audible.count == (mic || sound ? 1 : 0), try await asset.loadTracks(withMediaType: .video).count == 1
        else { throw CheckFailure("Unexpected track count in saved call") }
        guard let track = audible.first else { return }
        let channels = sound ? 2 : 1
        let reader = try AVAssetReader(asset: asset)
        let out = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: channels
        ])
        let provider = reader.outputProvider(for: out)
        try reader.start()
        var decoded = [Float]()
        while let sample = try await provider.next() {
            try sample.withUnsafeSampleBuffer { buffer in
                guard let data = buffer.dataBuffer else { throw CheckFailure("Missing decoded PCM") }
                var chunk = [Float](repeating: 0, count: data.dataLength / 4)
                let result = chunk.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(data, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!) }
                guard result == noErr else { throw CheckFailure("Cannot read decoded PCM") }
                decoded.append(contentsOf: chunk)
            }
        }
        guard reader.status == .completed, decoded.count >= channels * 72_000 else { throw CheckFailure("Incomplete decoded audio") }
        func amplitude(_ hz: Int, channel: Int, frames: Range<Int> = 24_000..<72_000) -> Double {
            var real = 0.0, imag = 0.0
            for i in frames {
                let value = Double(decoded[i * channels + channel])
                let angle = Double(i) * 2 * Double.pi * Double(hz) / 48_000
                real += cos(angle) * value; imag += sin(angle) * value
            }
            return hypot(real, imag) * 2 / Double(frames.count)
        }
        if switchInputs {
            guard decoded.count >= channels * 84_000 else { throw CheckFailure("Lost the end after switching microphones") }
            for channel in 0..<channels {
                for (range, voice) in [(4800..<19200, 1141), (28800..<38400, 0), (48000..<57600, 1453), (69600..<84000, 1141)] {
                    let far = amplitude(channel == 0 ? 389 : 673, channel: channel, frames: range)
                    let local = amplitude(voice == 0 ? 1141 : voice, channel: channel, frames: range)
                    guard far > 0.10, voice == 0 ? local < 0.015 : local > 0.09
                    else { throw CheckFailure("Lost a source at frame " + String(range.lowerBound) + " during input changes") }
                }
            }
            return
        }
        for channel in 0..<channels {
            let local = amplitude(1141, channel: channel), far = amplitude(channel == 0 ? 389 : 673, channel: channel)
            guard (mic ? local > 0.09 : local < 0.015), (sound ? far > 0.10 : far < 0.015)
            else { throw CheckFailure("Decoded call audio mismatch for " + preset.rawValue + " · mic " + String(local) + " · Mac " + String(far)) }
        }
    }

    private static func picture(at time: CMTime) throws -> CMSampleBuffer {
        var pixel: CVPixelBuffer?, desc: CMVideoFormatDescription?, sample: CMSampleBuffer?
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: time, decodeTimeStamp: .invalid)
        guard CVPixelBufferCreate(nil, 96, 64, kCVPixelFormatType_32BGRA, nil, &pixel) == kCVReturnSuccess, let pixel,
              CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: pixel, formatDescriptionOut: &desc) == noErr, let desc,
              CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: pixel, formatDescription: desc, sampleTiming: &timing,
                                                       sampleBufferOut: &sample) == noErr, let sample,
              let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true)
        else { throw CheckFailure("Cannot make the call fixture's screen sample") }
        let dict = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: NSMutableDictionary.self)
        dict[SCStreamFrameInfo.status] = SCFrameStatus.complete.rawValue
        return sample
    }
}
