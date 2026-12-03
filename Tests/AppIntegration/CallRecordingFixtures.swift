import ScreenCaptureKit
import AVFoundation

/// Feed known, independently identifiable voices through the real recorder and decode its published MP4.
enum CallRecordingFixtures {
    static func verify(in folder: URL, preset: RecordingQuality, mic: Bool, sound: Bool) async throws {
        let recorder = Recorder()
        let types = recorder.configureInputs(width: 96, height: 64, preset: preset, fps: 30, mic: mic, sound: sound)
        guard types.contains(.microphone) == mic, types.contains(.audio) == sound else { throw CheckFailure("Missing capture output") }
        let file = folder.appending(path: UUID().uuidString + ".mp4")
        let start = CMClockGetTime(CMClockGetHostTimeClock()) - CMTime(value: 2, timescale: 1)
        try await recorder.start(to: file, at: start)
        recorder.receive(try picture(at: start), .screen)
        let stereo = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 2, interleaved: true)!
        let mono = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 44_100, channels: 1, interleaved: true)!
        // Different device rates and callback order; the mic arrives 10 ms after the earliest Mac buffer.
        for block in 0..<95 {
            let time = start + CMTime(value: Int64(block), timescale: 50)
            let voice: [Float] = (0..<882).map { sample in
                Float(0.14 * sin(2 * Double.pi * 1141 * Double(block * 882 + sample) / 44_100))
            }
            var music = [Float]()
            for sample in 0..<960 {
                let phase = 2 * Double.pi * Double(block * 960 + sample) / 48_000
                music.append(Float(0.18 * sin(phase * 389)))
                music.append(Float(0.18 * sin(phase * 673)))
            }
            func microphone() throws {
                if mic { recorder.receive(try CallAudio.sample(voice, format: mono, at: time + CMTime(value: 1, timescale: 100)), .microphone) }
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
        func amplitude(_ hz: Int, channel: Int) -> Double {
            var real = 0.0, imag = 0.0
            for i in 24_000..<72_000 {
                let value = Double(decoded[i * channels + channel])
                let angle = Double(i) * 2 * Double.pi * Double(hz) / 48_000
                real += cos(angle) * value; imag += sin(angle) * value
            }
            return hypot(real, imag) / 24_000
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
