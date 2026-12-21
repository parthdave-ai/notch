import ScreenCaptureKit
import AVFoundation
import Accelerate
import VideoToolbox
import os

/// Records one region of the screen, plus sound, straight into a small HEVC file.
/// The Mac's own video chip does the compressing, and the screen only sends a frame when
/// something changed, so a still screen costs almost nothing.
///
/// START prepares one stream and opens the writer. Keep its first delivered screen update
/// while the writer opens so a still desktop can be recorded. `stop` finishes the file.
final class Recorder: NSObject, SCStreamOutput, SCStreamDelegate {
    private let queue = DispatchQueue(label: "notch.recorder")   // every frame and every write happens here, never on the main thread
    private var stream: SCStream?
    private var inputs: [SCStreamOutputType: AVAssetWriterInput] = [:]   // what the file will hold: picture, sound, microphone
    private var writer: AVAssetWriter?
    private var recordingFile: RecordingCopy.PendingRecording?
    private var tracks: [SCStreamOutputType: AVAssetWriterInput.SampleBufferReceiver] = [:]
    private var began = CMTime.positiveInfinity   // the moment START was pressed; nothing older goes into the file
    private var first: CMSampleBuffer?            // the newest picture from before START; it opens the file
    private var frames = RecordingFrameOrder()
    private var held: CMTime?                     // when the pause under way began; nil while recording
    private var gap = CMTime.zero                 // the time spent paused so far: taken off every timestamp written after
    private var callAudio: CallAudio?
    private var microphone: MicrophoneCapture?
    private var computerWatch: Task<Void, Never>?
    private let levels = OSAllocatedUnfairLock(initialState: RecordingLevels())
    private var pendingAudio = [CMSampleBuffer]()
    private var audioFailure: Error?
    private let lost = OSAllocatedUnfairLock<(() -> Void)?>(initialState: nil)   // called if the system ends the capture by itself

    /// Starts watching `region`. When SOUND and MIC are both enabled they share one playback track.
    /// `keeping` lists Notch windows that belong in the picture; see `Region.source`.
    /// The quality and frame rate come from the settings "quality" (SMALL, BALANCED, SHARP) and "fps" (30, 60).
    func prepare(_ region: Region, in content: SCShareableContent, keeping: [Int], mic: Bool, sound: Bool, lost: @escaping () -> Void) async throws {
        let source = try region.source(in: content, keeping: keeping)
        try await prepare(source: source, mic: mic, sound: sound, lost: lost)
    }

    func prepare(source: (filter: SCContentFilter, config: SCStreamConfiguration), mic: Bool, sound: Bool, lost: @escaping () -> Void) async throws {
        let (filter, config) = source
        let settings = UserDefaults.standard
        let preset = RecordingQuality(saved: settings.string(forKey: Prefs.quality))
        preset.sizeOutput(config)
        let fps: Int32 = settings.integer(forKey: Prefs.fps) == 30 ? 30 : 60
        config.minimumFrameInterval = CMTime(value: 1, timescale: fps)
        config.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange   // the encoder's own format, so nothing is converted
        config.colorSpaceName = CGColorSpace.sRGB
        config.colorMatrix = CGDisplayStream.yCbCrMatrix_ITU_R_709_2
        config.capturesAudio = sound
        config.sampleRate = 48000
        config.channelCount = 2
        config.excludesCurrentProcessAudio = true
        // Keep the screen and the Mac audio independent of microphone interruptions.
        config.captureMicrophone = false
        config.microphoneCaptureDeviceID = nil

        let types = configureInputs(width: config.width, height: config.height, preset: preset, fps: fps, mic: mic, sound: sound)
        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        for type in types where type != .microphone { try stream.addStreamOutput(self, type: type, sampleHandlerQueue: queue) }
        self.lost.withLock { $0 = lost }
        do {
            try await stream.startCapture()
            if mic {
                try Task.checkCancellation()
                let capture = MicrophoneCapture(samples: queue) { [weak self] buffer, name in
                    self?.receive(buffer, .microphone, newInput: name)
                }
                microphone = capture
                capture.start()
                // Wait for a real buffer, allowing time to retry a disappearing headset on the Mac mic.
                let deadline = ContinuousClock.now + .seconds(5)
                while levels.withLock({ $0.microphone.lastBuffer == nil }) {
                    guard ContinuousClock.now < deadline else { throw RecordingMicrophone.Unavailable() }
                    try await Task.sleep(for: .milliseconds(25))
                }
            }
        } catch {
            self.lost.withLock { $0 = nil }
            await microphone?.stop()
            microphone = nil
            try? await stream.stopCapture()
            throw error
        }
        self.stream = stream
        if sound {
            computerWatch = Task { [weak self] in
                while (try? await Task.sleep(for: .seconds(1))) != nil {
                    guard let self else { return }
                    // Reattach only the sound output if callbacks stop. A stream of silent PCM
                    // is healthy and doesn't need a retry. Never tear down the video or writer.
                    guard self.queue.sync(execute: { self.writer != nil && self.held == nil }),
                          self.levels.withLock({ $0.retryComputerAudio() }) else { continue }
                    try? stream.removeStreamOutput(self, type: .audio)
                    do { try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: self.queue) }
                    catch { Log.failed(.recording, "the computer audio output could not reconnect", error: error) }
                }
            }
        }
    }

    /// Create the file's tracks and return the distinct capture outputs that feed them.
    func configureInputs(width: Int, height: Int, preset: RecordingQuality, fps: Int32, mic: Bool, sound: Bool) -> Set<SCStreamOutputType> {
        let quality = preset.encoding
        inputs = [.screen: Self.videoInput(width: width, height: height, quality: quality.picture, fps: fps)]
        func track(_ codec: AudioFormatID, channels: Int, bitrate: Int) -> AVAssetWriterInput {
            AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: codec, AVSampleRateKey: 48000, AVNumberOfChannelsKey: channels, AVEncoderBitRateKey: bitrate,
            ])
        }
        callAudio = sound && mic ? CallAudio() : nil
        levels.withLock { $0 = RecordingLevels() }
        if sound { inputs[.audio] = track(callAudio == nil ? quality.codec : kAudioFormatMPEG4AAC, channels: 2, bitrate: quality.sound) }
        if mic && !sound { inputs[.microphone] = track(kAudioFormatMPEG4AAC, channels: 1, bitrate: quality.voice) }

        for input in inputs.values { input.expectsMediaDataInRealTime = true }
        var types = Set(inputs.keys)
        if mic { types.insert(.microphone) }
        return types
    }

    private static func videoInput(width: Int, height: Int, quality: Double, fps: Int32) -> AVAssetWriterInput {
        // Constant quality instead of a fixed bitrate: text stays sharp at any size, and the file
        // only grows when the picture actually moves.
        AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.hevc, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoEncoderSpecificationKey: [kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder as String: true],
            AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                                        AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                                        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2],
            AVVideoCompressionPropertiesKey: [
                AVVideoQualityKey: quality,
                AVVideoMaxKeyFrameIntervalKey: 600,          // a full frame every 600 changes: 10 s when busy, minutes when still
                AVVideoMaxKeyFrameIntervalDurationKey: 0,    // no time-based rule; full frames are the bulk of a quiet recording
                // A live encoder should release each WindowServer surface without waiting for future frames.
                AVVideoAllowFrameReorderingKey: false,
                AVVideoExpectedSourceFrameRateKey: fps,
            ] as [String: Any],
        ])
    }

    /// Begins the file at `url`, counting from this very moment. Call it after `prepare` has returned.
    func start(to url: URL, at now: CMTime = CMClockGetTime(CMClockGetHostTimeClock())) async throws {
        try queue.sync {
            let recordingFile = try RecordingCopy.PendingRecording(for: url)
            let writer = try AVAssetWriter(outputURL: recordingFile.file, fileType: .mp4)
            let tracks = try inputs.mapValues { try writer.checkedReceiver(for: $0) }
            try writer.start()
            writer.startSession(atSourceTime: now)
            self.writer = writer
            self.recordingFile = recordingFile
            self.tracks = tracks
            began = now
            levels.withLock { $0 = RecordingLevels(inputName: $0.inputName) }
            callAudio?.start(at: now)
            _ = opened()
        }
    }

    /// Stops taking pictures and sound until `resume`. The file skips the pause: it plays as if nothing were cut out.
    func pause() {
        queue.sync {
            guard held == nil else { return }
            _ = opened()
            let now = CMClockGetTime(CMClockGetHostTimeClock())
            finishAudio(at: now)
            held = now
        }
    }

    /// Carries on after `pause`. As at START, the newest picture from before this moment opens what follows,
    /// so the file shows the screen as it is now even if nothing on it moves for a while.
    func resume() {
        queue.sync {
            guard let held else { return }
            let now = CMClockGetTime(CMClockGetHostTimeClock())
            gap = gap + (now - held)
            began = now
            levels.withLock { $0 = RecordingLevels(inputName: $0.inputName) }
            self.held = nil
            callAudio?.start(at: now)
            _ = opened()
        }
    }

    func readLevels() -> (mic: RecordingLevels.Reading, mac: RecordingLevels.Reading, name: String) {
        levels.withLock { $0.read() }
    }

    func stream(_: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        receive(sample, type)
    }

    func receive(_ sample: CMSampleBuffer, _ type: SCStreamOutputType, newInput: String? = nil) {
        guard sample.isValid, sample.presentationTimeStamp.isNumeric else { return }
        if type != .screen {
            guard sample.numSamples > 0, let format = sample.formatDescription?.audioStreamBasicDescription,
                  format.mFormatID == kAudioFormatLinearPCM, let data = sample.dataBuffer else { return }
            if let newInput {
                callAudio?.inputChanged()
                levels.withLock { $0.inputName = newInput; $0.microphone = .init(lastSignal: .now) }
            }
            guard held == nil else { return }
            var top: Float = 0
            if format.mFormatFlags & kAudioFormatFlagIsFloat != 0, format.mBitsPerChannel == 32 {
                var length = 0, bytes: UnsafeMutablePointer<CChar>?
                CMBlockBufferGetDataPointer(data, atOffset: 0, lengthAtOffsetOut: &length, totalLengthOut: nil, dataPointerOut: &bytes)
                if length >= 4, let bytes {
                    bytes.withMemoryRebound(to: Float.self, capacity: length / 4) { vDSP_maxmgv($0, 1, &top, vDSP_Length(length / 4)) }
                }
            }
            levels.withLock { [top] in
                if type == .microphone { $0.microphone.observe(top, at: .now) }
                else { $0.computer.observe(top, at: .now) }
            }
        }
        if type == .screen {
            // Skip the "nothing changed" notices; they carry no picture.
            let info = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first
            guard info?[.status] as? Int == SCFrameStatus.complete.rawValue else { return }
            if writer == nil || held != nil { first = sample; return }
            if sample.presentationTimeStamp < began {
                // A pre-start update may arrive after the first picture of this segment was already written.
                // Saving it again would inject the older image at the same timestamp.
                if frames.canWrite(began, removing: gap) { first = sample }
                return
            }
            guard opened() else { first = sample; return }
        }
        if let callAudio, type != .screen, writer != nil, held == nil {
            do { try callAudio.append(sample, microphone: type == .microphone, emit: enqueueAudio) }
            catch { audioFailed(error) }
            return
        }
        guard held == nil, sample.presentationTimeStamp >= began else { return }   // sound from before START, or from a pause, is dropped
        write(sample, type)
    }

    private func audioFailed(_ error: Error) {
        guard audioFailure == nil else { return }
        audioFailure = error
        Log.failed(.recording, "the call audio could not be written", error: error)
        notifyStop()
    }

    private func finishAudio(at end: CMTime) {
        do { try callAudio?.finish(at: end, emit: enqueueAudio) }
        catch { audioFailed(error) }
    }

    private func enqueueAudio(_ sample: CMSampleBuffer) throws {
        if let audioFailure { throw audioFailure }
        // Store movie timestamps now so a retry after Resume keeps the preceding segment's timing.
        var timed = sample
        if gap != .zero {
            timed = try CMSampleBuffer(copying: sample, withNewTiming: sample.sampleTimingInfos().map {
                CMSampleTimingInfo(duration: $0.duration, presentationTimeStamp: $0.presentationTimeStamp - gap, decodeTimeStamp: .invalid)
            })
        }
        pendingAudio.append(timed)
        guard let receiver = tracks[.audio] else { throw AVError(.invalidSourceMedia) }
        while let next = pendingAudio.first, try receiver.appendImmediately(CMReadySampleBuffer(unsafeBuffer: next)) {
            pendingAudio.removeFirst()
        }
        if pendingAudio.count > 64 { throw AudioFailure.writerBackpressure }
    }

    /// Puts the picture from just before START into the file as its first frame, stamped with the START
    /// moment. False if the file refused it; the next frame offers it again.
    private func opened() -> Bool {
        guard let first else { return true }
        guard let timed = try? CMSampleBuffer(copying: first, withNewTiming: [
            CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: began, decodeTimeStamp: .invalid),
        ]), write(timed, .screen) else { return false }
        self.first = nil
        return true
    }

    /// Hands one picture or stretch of sound to the file. False if the file was not ready for it.
    @discardableResult private func write(_ sample: CMSampleBuffer, _ type: SCStreamOutputType) -> Bool {
        var sample = sample
        if type == .screen, !frames.canWrite(sample.presentationTimeStamp, removing: gap) { return true }
        if gap != .zero {   // after a pause, every timestamp moves back by the time spent paused
            guard let moved = try? CMSampleBuffer(copying: sample, withNewTiming: sample.sampleTimingInfos().map({
                CMSampleTimingInfo(duration: $0.duration, presentationTimeStamp: $0.presentationTimeStamp - gap, decodeTimeStamp: .invalid)
            })) else { return false }
            sample = moved
        }
        guard (try? tracks[type]?.appendImmediately(CMReadySampleBuffer(unsafeBuffer: sample))) == true else {
            // Backpressure drops one sample. A failed writer will never recover, so release the
            // capture and return to the controls for a fresh recording.
            if writer?.status == .failed { notifyStop() }
            return false
        }
        if type == .screen { frames.didWrite(at: sample.presentationTimeStamp) }
        return true
    }

    /// The system or the user (from the menu bar) ended the capture. Only the system's reason goes in the Mac's log.
    func stream(_: SCStream, didStopWithError error: Error) {
        if (error as? SCStreamError)?.code != .userStopped { Log.failed(.recording, "macOS stopped the recording", error: error) }
        notifyStop()
    }

    private func notifyStop() {
        let handler = lost.withLock { handler in
            defer { handler = nil }
            return handler
        }
        if let handler { DispatchQueue.main.async(execute: handler) }
    }

    private enum AudioFailure: Error { case writerBackpressure }
    struct PartialAudio: Error { let file: URL; let cause: Error }

    /// Ends the recording. Returns the finished file, or nil if nothing playable was made
    /// (which is also how a prepared recording that was never started is called off).
    func stop() async throws -> URL? {
        let end = CMClockGetTime(CMClockGetHostTimeClock())
        lost.withLock { $0 = nil }
        computerWatch?.cancel()
        await computerWatch?.value
        computerWatch = nil
        await microphone?.stop()
        microphone = nil
        try? await stream?.stopCapture()
        stream = nil
        let finished: (writer: AVAssetWriter, file: RecordingCopy.PendingRecording, end: CMTime, picture: Bool)? = queue.sync {
            guard let writer = self.writer, let file = recordingFile else { return nil }
            if writer.status == .writing, held == nil {
                _ = opened()
                finishAudio(at: end)
            }
            self.writer = nil
            recordingFile = nil
            began = .positiveInfinity
            return (writer, file, (held ?? end) - gap, frames.hasPicture && writer.status == .writing)
        }
        guard let (writer, file, movieEnd, rolled) = finished else { return nil }
        defer {
            queue.sync {
                tracks = [:]; first = nil; held = nil; gap = .zero
                frames = RecordingFrameOrder(); pendingAudio = []; audioFailure = nil
            }
        }
        guard rolled else {   // no picture ever arrived; cancelling also removes the empty file
            if let error = writer.error {
                Log.failed(.recording, "a recording's file could not be written", error: error)
                throw error
            }
            if writer.status == .writing { writer.cancelWriting() }
            Log.failed(.recording, "a recording got no picture")
            return nil
        }
        var incompleteAudio = audioFailure
        // A live receiver may have refused the last block temporarily. Finish the other tracks
        // so the writer can interleave and accept the queued audio before ending the session.
        if !pendingAudio.isEmpty, let audio = tracks[.audio] {
            for (type, track) in tracks where type != .audio { track.finish() }
            do { for sample in pendingAudio { try await audio.append(CMReadySampleBuffer(unsafeBuffer: sample)) } }
            catch { incompleteAudio = error }
            if writer.status == .writing { writer.endSession(atSourceTime: movieEnd); audio.finish() }
        } else {
            writer.endSession(atSourceTime: movieEnd)
            tracks.values.forEach { $0.finish() }
        }
        await writer.finishWriting()
        if writer.status != .completed, let error = writer.error {
            Log.failed(.recording, "a recording's file could not be finished", error: error)
            throw error
        }
        guard writer.status == .completed else { return nil }
        let saved: URL
        do { saved = try file.publish() }
        catch {
            Log.failed(.recording, "the finished movie could not be moved to its Desktop filename", error: error)
            if let incompleteAudio { throw PartialAudio(file: file.file, cause: incompleteAudio) }
            return file.file
        }
        if let incompleteAudio { throw PartialAudio(file: saved, cause: incompleteAudio) }
        return saved
    }
}
