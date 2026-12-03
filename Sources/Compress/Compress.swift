import AVFoundation
import VideoToolbox

/// Makes a smaller copy of a video, for sending: of a recording, from its card, and of any video dropped on the notch.
/// The picture is scaled and compressed again by the Mac's video chip, as the `Preset` says; every sound track is
/// mixed into one, so a recording's microphone and the Mac's own sound both play wherever the file is opened.
///
/// The encoders are the Mac's own. HEVC is the best one a Mac has: about half the bits of H.264 for the same picture.
/// AV1 would save a little more, but no Mac can write it, and the chat apps a copy is made for do not all play it.
enum Compress {
    enum Failure: Error { case chatSizeLimit }

    /// What is known of a video before anything is written.
    struct Facts: Equatable {
        var seconds: Double
        var size: CGSize    // the picture as it is stored, before any turn
        var sound: Bool
        var audioBits = Preset.sound
    }

    /// Offline encoding must keep every sample. A short cancellable wait on backpressure lets
    /// both track tasks exit before AVFoundation tears down their shared reader and writer.
    private static func append(_ sample: CMReadySampleBuffer<CMSampleBuffer.DynamicContent>,
                               to receiver: AVAssetWriterInput.SampleBufferReceiver, writer: AVAssetWriter) async throws {
        while true {
            try Task.checkCancellation()
            guard writer.status == .writing else { throw writer.error ?? AVError(.unknown) }
            if try receiver.appendImmediately(sample) { return }
            try await Task.sleep(for: .milliseconds(2))
        }
    }

    private static let audioSampleRate = 48_000.0

    /// Ask the same plain AAC encoder used by the writer which rates it can produce at 48 kHz.
    private static func supportedAudioBits(channels: Int) -> [Int] {
        guard let pcm = AVAudioFormat(standardFormatWithSampleRate: audioSampleRate, channels: AVAudioChannelCount(channels)),
              let aac = AVAudioFormat(settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: audioSampleRate,
                                                  AVNumberOfChannelsKey: channels]),
              let converter = AVAudioConverter(from: pcm, to: aac) else { return [] }
        return converter.applicableEncodeBitRates?.map(\.intValue) ?? []
    }

    /// A video opened for reading: its tracks, and what the copy has to know of its picture.
    struct Film {
        let asset: AVURLAsset
        let video: AVAssetTrack
        let voices: [AVAssetTrack]
        let length: CMTime
        let size: CGSize
        let turn: CGAffineTransform   // how a player turns the stored picture: a phone held upright
        let rate: Double              // pictures a second
        let audioChannels: Int
        let audioBits: Int
        let colour: [String: Any]?    // an HDR picture's colours, as the file names them; nil for an ordinary one

        init(_ source: URL) async throws {
            asset = AVURLAsset(url: source)
            let (length, tracks) = try await asset.load(.duration, .tracks)
            guard let video = tracks.first(where: { $0.mediaType == .video }), length.seconds > 0,
                  Int(exactly: length.seconds.rounded(.down)) != nil else { throw CocoaError(.fileReadCorruptFile) }
            (self.video, self.length) = (video, length)
            // A microphone recording can be mostly audio. Expanding its mono track into 96 kb/s stereo
            // made the compressed movie larger even when the screen image was nearly static.
            var audible: [AVAssetTrack] = [], mono = true, totalBits = 0.0, ratesKnown = true
            for track in tracks where track.mediaType == .audio {
                let (range, descriptions, bits) = try await track.load(.timeRange, .formatDescriptions, .estimatedDataRate)
                guard range.duration > .zero else { continue }
                audible.append(track)
                if descriptions.isEmpty || !descriptions.allSatisfy({
                    CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee.mChannelsPerFrame == 1
                }) { mono = false }
                if bits.isFinite && bits > 0 { totalBits += Double(bits) } else { ratesKnown = false }
            }
            voices = audible
            audioChannels = mono ? 1 : 2
            audioBits = audible.isEmpty ? 0 : Preset.audioBits(channels: audioChannels, sourceBits: ratesKnown ? totalBits : nil,
                                                                supported: Compress.supportedAudioBits(channels: audioChannels))
            let (size, turn, rate, kinds, traits) = try await video.load(.naturalSize, .preferredTransform, .nominalFrameRate, .formatDescriptions, .mediaCharacteristics)
            guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else { throw CocoaError(.fileReadCorruptFile) }
            (self.size, self.turn, self.rate) = (size, turn, Double(rate))
            // An iPhone films in HDR: ten bits a colour, and colours no ordinary picture has.
            let named = kinds.first.flatMap { kind in
                [(AVVideoColorPrimariesKey, kCMFormatDescriptionExtension_ColorPrimaries), (AVVideoTransferFunctionKey, kCMFormatDescriptionExtension_TransferFunction),
                 (AVVideoYCbCrMatrixKey, kCMFormatDescriptionExtension_YCbCrMatrix)].reduce(into: [String: Any]()) { colours, pair in
                    colours[pair.0] = CMFormatDescriptionGetExtension(kind, extensionKey: pair.1) as? String
                }
            }
            colour = traits.contains(.containsHDRVideo) && named?.count == 3 ? named : nil
        }

        var facts: Facts { Facts(seconds: length.seconds, size: size, sound: !voices.isEmpty, audioBits: audioBits) }
    }

    /// Encode privately on the destination volume. Only a finished, smaller movie receives a visible filename.
    static func run(_ source: URL, beside location: URL, as preset: Preset = .balanced,
                    progress: @escaping @MainActor (Double) -> Void) async throws -> (file: URL, bytes: Int)? {
        try Task.checkCancellation()
        let film = try await Film(source)
        let plan = preset.plan(size: film.size, seconds: film.length.seconds, sound: !film.voices.isEmpty, audioBits: film.audioBits)
        guard let original = try source.resourceValues(forKeys: [.fileSizeKey]).fileSize, original > 0 else { throw CocoaError(.fileReadCorruptFile) }
        let fm = FileManager.default
        let folder = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: location, create: true)
        defer { try? fm.removeItem(at: folder) }
        var pass = plan, overChatLimit = false
        for index in 0..<2 {
            let staged = folder.appending(path: "pass-\(index).mp4")
            let lower = index == 0 ? 0.0 : 0.75
            let upper = index == 0 && preset != .best ? 0.75 : 1.0
            try await write(film, pass, to: staged, piece: nil) { value in progress(lower + value * (upper - lower)) }
            try Task.checkCancellation()
            guard let size = try staged.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 0 else { throw CocoaError(.fileReadCorruptFile) }
            if preset.accepts(bytes: size, original: original, plan: plan) {
                await progress(1)
                try Task.checkCancellation()
                let file = try RecordingCopy.publish(staged, as: Preset.target(for: location))
                return (file, size)
            }
            overChatLimit = overChatLimit || (preset == .whatsapp && plan.fits && size < original && size > Preset.whatsappLimit)
            try fm.removeItem(at: staged)
            guard index == 0, let retry = preset.smallerPlan(after: plan, sourceBytes: original, seconds: film.length.seconds,
                                                             audioBits: film.audioBits, encodedBytes: size) else { break }
            pass = retry
        }
        if overChatLimit { throw Failure.chatSizeLimit }
        return nil
    }

    /// What the copy of `source` will weigh, in bytes, without making it. A preset with a fixed number of bits is
    /// plain arithmetic. For the others, a few short pieces spread over the video are compressed for real, pictures
    /// only, into the temporary folder, and the whole is worked out from what they weigh (`Preset.estimate`).
    static func estimate(_ film: Film, as preset: Preset) async throws -> Int {
        try Task.checkCancellation()
        let seconds = film.length.seconds, sound = !film.voices.isEmpty
        let plan = preset.plan(size: film.size, seconds: seconds, sound: sound, audioBits: film.audioBits)
        if let bits = plan.bits { return try Preset.weight(bits: bits, seconds: seconds, sound: sound, audioBits: film.audioBits) }

        // A short clip already costs one full trial. Measure the actual movie so variable frame
        // timing, keyframes and its audio track all contribute to the estimate shown in the chooser.
        if seconds <= 4.5 {
            let trial = FileManager.default.temporaryDirectory.appendingPathComponent("notch-trial-\(UUID().uuidString).mp4")
            defer { try? FileManager.default.removeItem(at: trial) }
            try await write(film, plan, to: trial, piece: nil) { _ in }
            guard let bytes = try trial.resourceValues(forKeys: [.fileSizeKey]).fileSize, bytes > 0 else { throw CocoaError(.fileReadCorruptFile) }
            return bytes
        }

        // Three pieces of a second, each in the middle of its third: enough to tell within a fifth or so, and quick
        // even at 4K.
        let piece = 1.0, count = 3
        let pieces = (0..<count).map { place in
            CMTimeRange(start: CMTime(seconds: seconds * (Double(place) + 0.5) / Double(count) - piece / 2, preferredTimescale: 600),
                        duration: CMTime(seconds: piece, preferredTimescale: 600))
        }
        var keys = [Int](), others = 0, frames = 0
        for range in pieces {
            try Task.checkCancellation()
            let trial = FileManager.default.temporaryDirectory.appendingPathComponent("notch-trial-\(UUID().uuidString).mp4")
            defer { try? FileManager.default.removeItem(at: trial) }
            try await write(film, plan, to: trial, piece: range) { _ in }
            let weights = try await pictureWeights(in: trial)
            guard let first = weights.first else { continue }
            keys.append(first)
            others += weights.dropFirst().reduce(0, +)
            frames += weights.count - 1
        }
        guard !keys.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        let sourceRate = film.rate.isFinite && film.rate > 0 ? film.rate : 30
        let kept = min(sourceRate, plan.rate ?? sourceRate)
        guard let total = Int(exactly: max(1, (seconds * kept).rounded())) else { throw CocoaError(.fileReadCorruptFile) }
        return try Preset.estimate(key: keys.reduce(0, +) / keys.count, others: others, frames: frames, total: total, seconds: seconds, sound: sound, audioBits: film.audioBits)
    }

    /// How many bytes each picture in `file` takes, in the order they were written: the first is the full picture a
    /// file begins with.
    private static func pictureWeights(in file: URL) async throws -> [Int] {
        guard let track = try await AVURLAsset(url: file).loadTracks(withMediaType: .video).first,
              let cursor = track.makeSampleCursorAtFirstSampleInDecodeOrder() else { return [] }
        var weights = [Int]()
        repeat { weights.append(Int(cursor.currentSampleStorageRange.length)) } while cursor.stepInDecodeOrder(byCount: 1) == 1
        return weights
    }

    /// Reads `film` and writes it again as `plan` says: all of it, with its sound, or just one `piece` of its
    /// pictures, for an estimate.
    private static func write(_ film: Film, _ plan: Preset.Plan, to target: URL, piece: CMTimeRange?, progress: @escaping @MainActor (Double) -> Void) async throws {
        // An HDR picture keeps its ten bits and its colours in HEVC. H.264 is for players that know neither, so there
        // it is brought down to an ordinary picture as it is read.
        let deep = film.colour != nil && !plan.h264
        let plain: [String: Any] = [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                                    AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2]

        // Reading: pictures come out decoded, in the encoder's own format; all the sound comes out as one mix.
        let reader = try AVAssetReader(asset: film.asset)
        if let piece { reader.timeRange = piece }
        var decoded: [String: Any] = [kCVPixelBufferPixelFormatTypeKey as String: deep ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]
        if film.colour != nil, !deep { decoded[AVVideoColorPropertiesKey] = plain }
        let frames = AVAssetReaderTrackOutput(track: film.video, outputSettings: decoded)
        let mix = film.voices.isEmpty || piece != nil ? nil : AVAssetReaderAudioMixOutput(audioTracks: film.voices, audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: audioSampleRate, AVNumberOfChannelsKey: film.audioChannels,
        ])

        // Writing. Constant quality, like the recorder, keeps text readable and lets a still screen cost almost
        // nothing; a fixed number of bits is for a copy that has to come in under a limit.
        var press: [String: Any] = [AVVideoMaxKeyFrameIntervalKey: Preset.keyEvery, AVVideoMaxKeyFrameIntervalDurationKey: 0, AVVideoAllowFrameReorderingKey: true]
        if let quality = plan.quality { press[AVVideoQualityKey] = quality }
        if let bits = plan.bits { press[AVVideoAverageBitRateKey] = bits }
        if plan.h264 { press[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel }
        if deep { press[AVVideoProfileLevelKey] = kVTProfileLevel_HEVC_Main10_AutoLevel as String }
        var written: [String: Any] = [
            AVVideoCodecKey: plan.h264 ? AVVideoCodecType.h264 : AVVideoCodecType.hevc, AVVideoWidthKey: plan.width, AVVideoHeightKey: plan.height,
            AVVideoCompressionPropertiesKey: press,
        ]
        if let colour = film.colour { written[AVVideoColorPropertiesKey] = deep ? colour : plain }
        let writer = try AVAssetWriter(outputURL: target, fileType: .mp4)
        let picture = AVAssetWriterInput(mediaType: .video, outputSettings: written)
        picture.transform = plan.displayTransform(from: film.size, preferred: film.turn)
        let track = mix.map { _ in
            // Plain AAC, the kind every player and chat app plays. The thriftier HE-AAC was used here before: QuickTime
            // played it, but browsers, chat apps and other players showed the picture in silence.
            AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: audioSampleRate, AVNumberOfChannelsKey: film.audioChannels, AVEncoderBitRateKey: film.audioBits,
            ])
        }
        // Asking for a provider or a receiver is also what adds the track to the reader or the writer.
        guard reader.canAdd(frames) else { throw AVError(.decoderNotFound) }
        let pictures = reader.outputProvider(for: frames), into = try writer.checkedReceiver(for: picture)
        let sounds = try mix.map {
            guard reader.canAdd($0) else { throw AVError(.decoderNotFound) }
            return reader.outputProvider(for: $0)
        }
        let onto = try track.map { try writer.checkedReceiver(for: $0) }

        let start = piece?.start ?? .zero, length = (piece?.duration ?? film.length).seconds
        // Keep one source picture per output frame interval. Compare rational timestamps so
        // rates such as 33, 50 and 59.94 or a variable-rate capture stay on the same 30 Hz grid.
        let cappedScale = plan.rate.map { CMTimeScale($0) }
        try Task.checkCancellation()
        do {
            try reader.start()
            try writer.start()
            writer.startSession(atSourceTime: start)
            // Picture and sound are copied side by side at utility priority so heavy encoding never starves
            // interactive UI or event taps; each waits whenever the file is not ready for more.
            try await withThrowingTaskGroup(of: Void.self) { both in
                both.addTask(priority: .utility) {
                    var told = Date.distantPast
                    var previousInterval: Int64?
                    while let frame = try await pictures.next() {
                        try Task.checkCancellation()
                        let at = frame.presentationTimeStamp.seconds
                        if at.isFinite, told.timeIntervalSinceNow < -0.1 {
                            told = Date()
                            let frac = min(max((at - start.seconds) / max(length, 0.001), 0), 1)
                            await progress(frac)
                        }
                        if let cappedScale {
                            let elapsed = CMTimeSubtract(frame.presentationTimeStamp, start)
                            guard elapsed.isNumeric else { throw CocoaError(.fileReadCorruptFile) }
                            let interval = elapsed.convertScale(cappedScale, method: .roundTowardNegativeInfinity).value
                            if let previousInterval, interval <= previousInterval { continue }
                            previousInterval = interval
                        }
                        try await append(frame, to: into, writer: writer)
                    }
                    try Task.checkCancellation()
                    into.finish()
                }
                if let sounds, let onto {
                    both.addTask(priority: .utility) {
                        while let piece = try await sounds.next() {
                            try Task.checkCancellation()
                            try await append(piece, to: onto, writer: writer)
                        }
                        try Task.checkCancellation()
                        onto.finish()
                    }
                }
                while try await both.next() != nil {}
            }
            try Task.checkCancellation()
            guard writer.status == .writing, reader.status != .failed else { throw writer.error ?? reader.error ?? AVError(.unknown) }
            // Screen recordings can hold the last frame for seconds. Carry that edit through even when
            // the frame-rate cap drops the last sample, or a sparse video has no audio to mark its end.
            writer.endSession(atSourceTime: piece?.end ?? film.length)
            await writer.finishWriting()
            try Task.checkCancellation()
            guard writer.status == .completed, reader.status != .failed else { throw writer.error ?? reader.error ?? AVError(.unknown) }
            await progress(1)
        } catch {
            // The task group has joined every read and append. Calling either cancellation method
            // concurrently with those operations can crash inside AVFoundation.
            if reader.status == .reading { reader.cancelReading() }
            if writer.status == .writing { writer.cancelWriting() }
            try Task.checkCancellation()
            throw error
        }
    }
}
