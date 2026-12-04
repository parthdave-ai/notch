import AVFoundation
import CoreAudio
import os

/// A dedicated input-only device can deliver its native samples directly, without AudioQueue's input buffering.
/// The hardware callback copies channel zero into a bounded pool. Filtering and recognition run off its thread.
final class DirectDictationInput: @unchecked Sendable {
    private let device: AudioDeviceID
    private let worker: DispatchQueue
    private let free: OSAllocatedUnfairLock<[AVAudioPCMBuffer]>
    private let receive: @Sendable (AVAudioPCMBuffer) -> Void
    private let failed: @Sendable () -> Void
    private let invalid = OSAllocatedUnfairLock(initialState: false)
    private var reader: AudioDeviceIOProcID?
    private var rate = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyNominalSampleRate, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    private let rateChanged: AudioObjectPropertyListenerBlock
    private var observingRate = false

    init?(device: AudioDeviceID?, worker: DispatchQueue, receive: @escaping @Sendable (AVAudioPCMBuffer) -> Void, failed: @escaping @Sendable () -> Void) {
        guard let device else { return nil }
        var outputs = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams, mScope: kAudioObjectPropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
        var bytes: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(device, &outputs, 0, nil, &bytes) == noErr, bytes == 0 else { return nil }
        var input = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreamFormat, mScope: kAudioObjectPropertyScopeInput, mElement: kAudioObjectPropertyElementMain)
        var format = AudioStreamBasicDescription()
        bytes = UInt32(MemoryLayout.size(ofValue: format))
        guard AudioObjectGetPropertyData(device, &input, 0, nil, &bytes, &format) == noErr,
              format.mFormatID == kAudioFormatLinearPCM, format.mFormatFlags & kAudioFormatFlagIsFloat != 0,
              format.mFormatFlags & kAudioFormatFlagIsBigEndian == 0, format.mBitsPerChannel == 32, format.mSampleRate == 48_000 else { return nil }
        self.device = device
        self.worker = worker
        self.receive = receive
        self.failed = failed
        self.rateChanged = { _, _ in failed() }
        let buffers = (0..<32).compactMap { _ in AVAudioPCMBuffer(pcmFormat: DictationVoiceIsolation.format, frameCapacity: DictationVoiceIsolation.framesPerBuffer) }
        guard buffers.count == 32 else { return nil }
        free = OSAllocatedUnfairLock(initialState: buffers)
    }

    func start() -> Bool {
        guard (try? AudioHardwareDevice(id: device).nominalSampleRate) == 48_000 else { return false }
        guard AudioDeviceCreateIOProcIDWithBlock(&reader, device, nil, { [weak self] _, data, _, _, _ in
            self?.copy(data.pointee.mBuffers)
        }) == noErr, let reader else { return false }
        observingRate = AudioObjectAddPropertyListenerBlock(device, &rate, worker, rateChanged) == noErr
        guard observingRate, AudioDeviceStart(device, reader) == noErr else { stop(); return false }
        return true
    }

    private func copy(_ data: AudioBuffer) {
        guard data.mDataByteSize > 0, !invalid.withLock({ $0 }) else { return }
        let channels = Int(data.mNumberChannels)
        guard channels > 0, let floats = data.mData?.assumingMemoryBound(to: Float.self) else { return }
        let frames = Int(data.mDataByteSize) / (MemoryLayout<Float>.size * channels)
        var offset = 0
        while offset < frames {
            guard let buffer = free.withLock({ $0.popLast() }) else {
                invalid.withLock { $0 = true }
                worker.async(execute: failed)
                return
            }
            let count = min(Int(buffer.frameCapacity), frames - offset)
            let dest = buffer.floatChannelData![0]
            if channels == 1 { dest.update(from: floats + offset, count: count) }
            else { for frame in 0..<count { dest[frame] = floats[(offset + frame) * channels] } }
            buffer.frameLength = AVAudioFrameCount(count)
            worker.async { [self] in
                receive(buffer)
                free.withLock { $0.append(buffer) }
            }
            offset += count
        }
    }

    func stop() {
        if observingRate { AudioObjectRemovePropertyListenerBlock(device, &rate, worker, rateChanged); observingRate = false }
        if let reader {
            AudioDeviceStop(device, reader)
            AudioDeviceDestroyIOProcID(device, reader)
            self.reader = nil
        }
        worker.sync {}   // Every already captured frame reaches the filter before its tail is flushed.
    }
}
