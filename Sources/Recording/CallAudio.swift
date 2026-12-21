import AVFoundation

/// One stereo playback track, aligned to the capture timestamps. All methods run on the recorder queue.
final class CallAudio {
    static let rate: Int32 = 48_000
    private static let frames = 1_536
    private static let stereo = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(rate), channels: 2, interleaved: true)!
    private let mic = PCM(channels: 1), sound = PCM(channels: 2)
    private var echo = SpeakerEcho()
    private var blocks = [Int64: Block]()
    private var origin = CMTime.zero
    private var read: Int64 = 0, micEnd: Int64 = 0, soundEnd: Int64 = 0
    private final class Block {
        var left = [Float](repeating: 0, count: frames)
        var right = [Float](repeating: 0, count: frames)
        var voice = [Float](repeating: 0, count: frames)
    }

    /// Start and Resume each get a fresh timeline and acoustic reference.
    func start(at time: CMTime) {
        origin = time
        read = 0; micEnd = 0; soundEnd = 0
        blocks.removeAll()
        inputChanged()
        sound.converter = nil
    }

    /// Keep the pending stereo blocks and the movie clock when only the microphone changes.
    func inputChanged() {
        echo = SpeakerEcho()
        mic.converter = nil
    }

    private func frame(at time: CMTime) -> Int64 {
        (time - origin).convertScale(Self.rate, method: .roundHalfAwayFromZero).value
    }

    func append(_ sample: CMSampleBuffer, microphone: Bool, emit: (CMSampleBuffer) throws -> Void) throws {
        let source = microphone ? mic : sound
        let pcm = try source.convert(sample)
        guard let channels = pcm.floatChannelData else { throw AVError(.invalidSourceMedia) }
        let count = Int(pcm.frameLength), start = frame(at: sample.presentationTimeStamp)
        var offset = Int(min(Int64(count), max(0, read - start)))
        while offset < count {
            let index = start + Int64(offset), key = index / Int64(Self.frames)
            let block = blocks[key] ?? Block()
            blocks[key] = block
            let local = Int(index % Int64(Self.frames)), length = min(count - offset, Self.frames - local)
            let target = local..<(local + length)
            if microphone {
                block.voice.replaceSubrange(target, with: UnsafeBufferPointer(start: channels[0] + offset, count: length))
            } else {
                block.left.replaceSubrange(target, with: UnsafeBufferPointer(start: channels[0] + offset, count: length))
                block.right.replaceSubrange(target, with: UnsafeBufferPointer(start: channels[1] + offset, count: length))
            }
            offset += length
        }
        let end = start + Int64(count)
        if microphone { micEnd = max(micEnd, end) } else { soundEnd = max(soundEnd, end) }
        // A silent or unplugged source must not stall the other source. Allow callback jitter before filling a gap.
        let ready = max(min(micEnd, soundEnd), max(micEnd, soundEnd) - Int64(Self.rate / 3))
        try drain(to: ready / Int64(Self.frames) * Int64(Self.frames), emit: emit)
    }

    func finish(at time: CMTime, emit: (CMSampleBuffer) throws -> Void) throws {
        try drain(to: min(max(micEnd, soundEnd), frame(at: time)), emit: emit)
    }

    private func drain(to end: Int64, emit: (CMSampleBuffer) throws -> Void) throws {
        let frames = Int64(Self.frames)
        while read < end {
            guard let key = blocks.keys.min() else { read = end; return }
            let position = key * frames
            if position > read {
                echo = SpeakerEcho()
                read = min(position, end)
                continue
            }
            let block = blocks.removeValue(forKey: key)!
            let count = Int(min(frames, end - read))
            let reference = zip(block.left, block.right).map { ($0 + $1) * 0.5 }
            let clean = echo.clean(block.voice, reference: reference)
            var samples = [Float](repeating: 0, count: count * 2)
            // Keep speech at its recorded level and reserve a soft knee for simultaneous loud peaks.
            func limited(_ value: Float) -> Float {
                let magnitude = abs(value)
                guard magnitude > 0.9 else { return value }
                return copysign(1 - 0.01 / (magnitude - 0.8), value)
            }
            for i in 0..<count {
                samples[i * 2] = limited(block.left[i] + clean[i])
                samples[i * 2 + 1] = limited(block.right[i] + clean[i])
            }
            try emit(Self.sample(samples, format: Self.stereo, at: origin + CMTime(value: read, timescale: Self.rate)))
            read += Int64(count)
        }
    }

    /// Interleaved Float32 PCM with an owned backing store that AVAssetWriter may retain.
    static func sample(_ data: [Float], format: AVAudioFormat, at time: CMTime) throws -> CMSampleBuffer {
        let bytes = data.count * MemoryLayout<Float>.stride
        var buffer: CMBlockBuffer?, sample: CMSampleBuffer?
        guard bytes > 0, CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: bytes,
            blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: bytes, flags: 0, blockBufferOut: &buffer) == noErr,
              let buffer, CMBlockBufferReplaceDataBytes(with: data, blockBuffer: buffer, offsetIntoDestination: 0, dataLength: bytes) == noErr,
              CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: buffer, formatDescription: format.formatDescription,
                sampleCount: data.count / Int(format.channelCount), presentationTimeStamp: time, packetDescriptions: nil, sampleBufferOut: &sample) == noErr,
              let sample else { throw AVError(.invalidSourceMedia) }
        return sample
    }

    /// Keep a resampler per source across callbacks.
    private final class PCM {
        let format: AVAudioFormat
        var converter: AVAudioConverter?
        init(channels: AVAudioChannelCount) { format = AVAudioFormat(standardFormatWithSampleRate: Double(rate), channels: channels)! }

        func convert(_ sample: CMSampleBuffer) throws -> AVAudioPCMBuffer {
            guard let description = sample.formatDescription, CMFormatDescriptionGetMediaSubType(description) == kAudioFormatLinearPCM,
                  sample.numSamples > 0, let frames = AVAudioFrameCount(exactly: sample.numSamples) else { throw AVError(.invalidSourceMedia) }
            let input = AVAudioFormat(cmAudioFormatDescription: description)
            guard input.sampleRate > 0, let buffer = AVAudioPCMBuffer(pcmFormat: input, frameCapacity: frames) else { throw AVError(.invalidSourceMedia) }
            buffer.frameLength = frames
            guard CMSampleBufferCopyPCMDataIntoAudioBufferList(sample, at: 0, frameCount: Int32(frames), into: buffer.mutableAudioBufferList) == noErr
            else { throw AVError(.invalidSourceMedia) }
            if input == format { return buffer }
            if converter?.inputFormat != input {
                converter = AVAudioConverter(from: input, to: format)
                converter?.primeMethod = .none
            }
            guard let converter, let capacity = AVAudioFrameCount(exactly: ceil(Double(frames) * format.sampleRate / input.sampleRate) + 16),
                  let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { throw AVError(.decoderNotFound) }
            var supplied = false, error: NSError?
            let result = converter.convert(to: output, error: &error) { _, state in
                state.pointee = supplied ? .noDataNow : .haveData
                defer { supplied = true }
                return supplied ? nil : buffer
            }
            guard result != .error else { throw error ?? AVError(.invalidSourceMedia) }
            return output
        }
    }
}
