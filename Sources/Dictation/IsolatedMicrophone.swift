import AVFoundation
import AudioToolbox
import CoreAudio

/// Apple's voice-isolation effect processes mono PCM without opening an input or an output device.
/// Keep one instance per dictation so the filter's delayed samples belong to that session alone.
final class DictationVoiceIsolation {
    static let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
    static let framesPerBuffer: AVAudioFrameCount = 960  // 20 ms
    private let unit: AudioUnit
    private var input: AVAudioPCMBuffer?
    private var position = 0.0
    private var tailFrames: AVAudioFrameCount = 0

    init() throws {
        var description = AudioComponentDescription(componentType: kAudioUnitType_Effect, componentSubType: kAudioUnitSubType_AUSoundIsolation,
                                                    componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0)
        guard let component = AudioComponentFindNext(nil, &description) else { throw CocoaError(.featureUnsupported) }
        var created: AudioUnit?
        try checkAudioStatus(AudioComponentInstanceNew(component, &created))
        guard let created else { throw CocoaError(.featureUnsupported) }
        unit = created
        for scope in [kAudioUnitScope_Input, kAudioUnitScope_Output] {
            try checkAudioStatus(AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, scope, 0,
                                                     Self.format.streamDescription, UInt32(MemoryLayout<AudioStreamBasicDescription>.size)))
        }
        var pull = AURenderCallbackStruct(inputProc: { ref, _, _, _, frames, list in
            let filter = Unmanaged<DictationVoiceIsolation>.fromOpaque(ref).takeUnretainedValue()
            guard let sound = filter.input, frames == sound.frameLength, let samples = sound.floatChannelData?[0],
                  let list, list.pointee.mNumberBuffers == 1 else { return kAudioUnitErr_NoConnection }
            let bytes = Int(frames) * MemoryLayout<Float>.size
            if let destination = list.pointee.mBuffers.mData {
                guard Int(list.pointee.mBuffers.mDataByteSize) >= bytes else { return kAudioUnitErr_TooManyFramesToProcess }
                memcpy(destination, samples, bytes)
            } else { list.pointee.mBuffers.mData = UnsafeMutableRawPointer(samples) }
            list.pointee.mBuffers.mDataByteSize = UInt32(bytes)
            return noErr
        }, inputProcRefCon: Unmanaged.passUnretained(self).toOpaque())
        try checkAudioStatus(AudioUnitSetProperty(unit, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, &pull, UInt32(MemoryLayout.size(ofValue: pull))))
        try checkAudioStatus(AudioUnitInitialize(unit))
        var delay = 0.0, size = UInt32(MemoryLayout<Double>.size)
        try checkAudioStatus(AudioUnitGetProperty(unit, kAudioUnitProperty_Latency, kAudioUnitScope_Global, 0, &delay, &size))
        guard delay.isFinite, (0...1).contains(delay) else { throw CocoaError(.featureUnsupported) }
        tailFrames = AVAudioFrameCount(ceil(delay * Self.format.sampleRate))
    }

    deinit {
        AudioUnitUninitialize(unit)
        AudioComponentInstanceDispose(unit)
    }

    /// Called serially on the input callback queue. The effect pulls from this buffer synchronously.
    func process(_ sound: AVAudioPCMBuffer) throws -> AVAudioPCMBuffer {
        guard sound.format == Self.format, sound.frameLength > 0, sound.frameLength <= Self.framesPerBuffer,
              let output = AVAudioPCMBuffer(pcmFormat: Self.format, frameCapacity: sound.frameLength) else { throw CocoaError(.featureUnsupported) }
        output.frameLength = sound.frameLength
        var time = AudioTimeStamp(), flags = AudioUnitRenderActionFlags()
        time.mSampleTime = position
        time.mFlags = .sampleTimeValid
        input = sound
        defer { input = nil }
        try checkAudioStatus(AudioUnitRender(unit, &flags, &time, 0, sound.frameLength, output.mutableAudioBufferList))
        position += Double(sound.frameLength)
        return output
    }

    /// The last syllable can still be inside the filter when the user presses Stop.
    func finish(_ receive: (AVAudioPCMBuffer) -> Void) throws {
        guard position > 0, tailFrames > 0, let silence = AVAudioPCMBuffer(pcmFormat: Self.format, frameCapacity: Self.framesPerBuffer),
              let samples = silence.floatChannelData?[0] else { return }
        samples.update(repeating: 0, count: Int(silence.frameCapacity))
        while tailFrames > 0 {
            silence.frameLength = min(tailFrames, silence.frameCapacity)
            receive(try process(silence))
            tailFrames -= silence.frameLength
        }
    }
}

/// Its standby effect is accessed on Dictation's serial open/close queue. The microphone only opens on demand.
final class IsolatedMicrophone: @unchecked Sendable {
    private var standby: Capture?
    func prepare(clean: Bool) {
        if let standby, (standby.filter != nil) != clean { discardStandby() }
        if standby == nil { standby = try? Capture(clean: clean) }
    }
    func discardStandby() { standby?.dispose(); standby = nil }

    func open(clean: Bool, shouldStart: @escaping @Sendable () -> Bool, receive: @escaping @Sendable (AVAudioPCMBuffer) -> Void,
              routeChanged: @escaping @Sendable () -> Void, failed: @escaping @Sendable (Error) -> Void) throws -> Dictation.CloseMicrophone {
        guard shouldStart() else { throw CancellationError() }
        if let standby, standby.device != (try? AudioHardwareSystem.shared.defaultInputDevice?.id) || (standby.filter != nil) != clean { discardStandby() }
        let capture = try standby ?? Capture(clean: clean)
        standby = nil
        do { try capture.start(shouldStart: shouldStart, receive: receive, routeChanged: routeChanged, failed: failed) }
        catch { capture.dispose(); throw error }
        return { capture.close() }
    }

    /// Start, dispose and close run on the owner's serial lifecycle queue. Only callbacks use the scratch buffer and stopped flag.
    private final class Capture: @unchecked Sendable {
        let callbacks = DispatchQueue(label: "notch.dictation.input", qos: .userInteractive)
        let filter: DictationVoiceIsolation?
        let samples: AVAudioPCMBuffer
        let device: AudioObjectID?
        private var receive: @Sendable (AVAudioPCMBuffer) -> Void = { _ in }
        private var failed: @Sendable (Error) -> Void = { _ in }
        private var changed: AudioObjectPropertyListenerBlock = { _, _ in }
        private let system = AudioObjectID(kAudioObjectSystemObject)
        private var direct: DirectDictationInput?
        private var queue: AudioQueueRef?
        private var routes: [AudioObjectPropertyAddress] = []
        private var stopped = false

        init(clean: Bool) throws {
            device = try AudioHardwareSystem.shared.defaultInputDevice?.id
            filter = clean ? try DictationVoiceIsolation() : nil
            guard let buffer = AVAudioPCMBuffer(pcmFormat: DictationVoiceIsolation.format, frameCapacity: DictationVoiceIsolation.framesPerBuffer)
            else { throw CocoaError(.featureUnsupported) }
            samples = buffer
            direct = DirectDictationInput(device: device, worker: callbacks, receive: { [weak self] in self?.deliver($0) },
                                          failed: { [weak self] in self?.failed(CocoaError(.featureUnsupported)) })
            if direct == nil {
                do { try prepareQueue() } catch { dispose(); throw error }
            }
        }

        deinit { dispose() }

        private func prepareQueue() throws {
            var description = DictationVoiceIsolation.format.streamDescription.pointee
            // AudioQueue accepts interleaved PCM. With one channel the memory layout is identical.
            description.mFormatFlags &= ~kAudioFormatFlagIsNonInterleaved
            try checkAudioStatus(AudioQueueNewInputWithDispatchQueue(&queue, &description, 0, callbacks) { [weak self] queue, buffer, _, _, _ in
                self?.hear(buffer, on: queue)
            })
            guard let queue else { throw CocoaError(.featureUnsupported) }
            let bytes = samples.frameCapacity * description.mBytesPerFrame
            for _ in 0..<6 {
                var buffer: AudioQueueBufferRef?
                try checkAudioStatus(AudioQueueAllocateBuffer(queue, bytes, &buffer))
                guard let buffer else { throw CocoaError(.featureUnsupported) }
                try checkAudioStatus(AudioQueueEnqueueBuffer(queue, buffer, 0, nil))
            }
        }

        func start(shouldStart: @Sendable () -> Bool, receive: @escaping @Sendable (AVAudioPCMBuffer) -> Void,
                   routeChanged: @escaping @Sendable () -> Void, failed: @escaping @Sendable (Error) -> Void) throws {
            self.receive = receive
            self.failed = failed
            changed = { _, _ in routeChanged() }
            for selector in [kAudioHardwarePropertyDefaultInputDevice, kAudioHardwarePropertyDefaultOutputDevice] {
                var route = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
                try checkAudioStatus(AudioObjectAddPropertyListenerBlock(system, &route, callbacks, changed))
                routes.append(route)
            }
            guard shouldStart() else { throw CancellationError() }
            if direct?.start() == true { return }
            direct = nil
            if queue == nil { try prepareQueue() }
            guard let queue, shouldStart() else { throw CancellationError() }
            try checkAudioStatus(AudioQueueStart(queue, nil))
        }

        private func deliver(_ buffer: AVAudioPCMBuffer) {
            guard !stopped else { return }
            do { receive(try filter?.process(buffer) ?? buffer) }
            catch { stopped = true; failed(error) }
        }

        private func hear(_ buffer: AudioQueueBufferRef, on queue: AudioQueueRef) {
            guard !stopped else { return }
            do {
                let bytes = buffer.pointee.mAudioDataByteSize, stride = UInt32(MemoryLayout<Float>.size)
                guard bytes <= samples.frameCapacity * stride, bytes.isMultiple(of: stride) else { throw CocoaError(.featureUnsupported) }
                samples.frameLength = bytes / stride
                if bytes > 0 { memcpy(samples.floatChannelData![0], buffer.pointee.mAudioData, Int(bytes)) }
                try checkAudioStatus(AudioQueueEnqueueBuffer(queue, buffer, 0, nil))
                if bytes > 0 { deliver(samples) }
            } catch {
                stopped = true
                failed(error)
            }
        }

        func dispose() {
            for var route in routes { AudioObjectRemovePropertyListenerBlock(system, &route, callbacks, changed) }
            routes.removeAll()
            direct?.stop()
            direct = nil
            guard let queue else { return }
            callbacks.sync { stopped = true }
            AudioQueueDispose(queue, true)
            self.queue = nil
        }

        func close() {
            dispose()
            do { try filter?.finish(receive) }
            catch { failed(error) }
        }
    }
}

private func checkAudioStatus(_ code: OSStatus) throws {
    guard code == noErr else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(code)) }
}
