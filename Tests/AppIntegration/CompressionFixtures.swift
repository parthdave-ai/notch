import AVFoundation

/// Short, locally generated movies for running the production codecs without a screen or microphone.
enum CompressionFixtures {
    static let seconds = 5, fps: Int32 = 33
    static let width = 320, height = 192

    static func picture(in folder: URL) async throws -> URL {
        let url = folder.appending(path: "Moving.mov")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.proRes422, AVVideoWidthKey: width, AVVideoHeightKey: height
        ])
        input.transform = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: CGFloat(height), ty: 0)
        let receiver = try writer.checkedReceiver(for: input)
        try writer.start()
        writer.startSession(atSourceTime: .zero)
        defer { if writer.status == .writing { writer.cancelWriting() } }
        for index in 0..<Int(fps)*seconds {
            var raw: CVPixelBuffer?
            guard CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &raw) == kCVReturnSuccess,
                  let raw else { throw CheckFailure("Cannot allocate synthetic video frame") }
            CVPixelBufferLockBaseAddress(raw, [])
            let base = CVPixelBufferGetBaseAddress(raw)!, stride = CVPixelBufferGetBytesPerRow(raw)
            for y in 0..<height {
                let row = base.advanced(by: y * stride).assumingMemoryBound(to: UInt32.self)
                for x in 0..<width {
                    let band = (x + 3 * index) % 90 < 30
                    row[x] = band ? 0xffeeccaa : 0xff183350 + UInt32(y)
                }
            }
            CVPixelBufferUnlockBaseAddress(raw, [])
            var format: CMVideoFormatDescription?, sample: CMSampleBuffer?
            var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: fps),
                                            presentationTimeStamp: CMTime(value: Int64(index), timescale: fps), decodeTimeStamp: .invalid)
            guard CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: raw, formatDescriptionOut: &format) == noErr,
                  let format, CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: raw, formatDescription: format,
                                                                        sampleTiming: &timing, sampleBufferOut: &sample) == noErr,
                  let sample else { throw CheckFailure("Cannot create synthetic sample") }
            try await receiver.append(CMReadySampleBuffer(unsafeBuffer: sample))
        }
        receiver.finish()
        writer.endSession(atSourceTime: CMTime(value: Int64(seconds), timescale: 1))
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? CheckFailure("Synthetic picture failed") }
        return url
    }

    static func tone(in folder: URL, name: String, channels: Int, active: Range<Int>) throws -> URL {
        let rate = 48_000
        let url = folder.appending(path: name + ".m4a")
        let file = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC_HE, AVNumberOfChannelsKey: channels, AVSampleRateKey: rate,
            AVEncoderBitRateKey: channels == 2 ? 48_000 : 32_000
        ], commonFormat: .pcmFormatFloat32, interleaved: false)
        let count = rate * seconds
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(count)),
              let samples = buffer.floatChannelData else { throw CheckFailure("Cannot allocate synthetic audio") }
        buffer.frameLength = buffer.frameCapacity
        for channel in 0..<channels {
            for index in 0..<count {
                samples[channel][index] = active.contains(index / rate) ? Float(0.2 * sin(2 * Double.pi * Double(440 + 220 * channel) * Double(index) / Double(rate))) : 0
            }
        }
        try file.write(from: buffer)
        return url
    }

    static func movie(picture: URL, audio: [URL], to url: URL) async throws {
        let composition = AVMutableComposition()
        for (file, kind) in [(picture, AVMediaType.video)] + audio.map({ ($0, .audio) }) {
            let asset = AVURLAsset(url: file)
            guard let source = try await asset.loadTracks(withMediaType: kind).first,
                  let track = composition.addMutableTrack(withMediaType: kind, preferredTrackID: kCMPersistentTrackID_Invalid)
            else { throw CheckFailure("Missing fixture track") }
            let length = try await min(source.load(.timeRange).duration, CMTime(value: Int64(seconds), timescale: 1))
            try track.insertTimeRange(CMTimeRange(start: .zero, duration: length), of: source, at: .zero)
            if kind == .video { track.preferredTransform = try await source.load(.preferredTransform) }
        }
        guard let export = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough)
        else { throw CheckFailure("Cannot create fixture export") }
        try await export.export(to: url, as: .mov)
    }
}
