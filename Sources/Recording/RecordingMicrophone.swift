import AVFoundation
import CoreAudio

/// A read-only snapshot. Opening an input to find out whether it is busy can itself switch a headset's audio route.
struct RecordingMicrophone {
    struct Unavailable: Error {}
    let defaultID: String?
    let availableIDs: Set<String>
    let activeIDs: Set<String>
    let unknownActivity: Bool
    let unidentifiedInput: Bool
    var builtInID: String? = nil

    var mayBeInUse: Bool { unknownActivity || unidentifiedInput || !activeIDs.isEmpty }

    /// While MIC is enabled, if macOS doesn't expose process usage, capture
    /// uses the default input. An observed busy input must resolve to a device we can actually share.
    var deviceID: String? {
        if activeIDs.isEmpty && !unidentifiedInput { return defaultID.flatMap { availableIDs.contains($0) ? $0 : nil } }
        let shared = availableIDs.intersection(activeIDs)
        if let defaultID, shared.contains(defaultID) { return defaultID }
        return shared.count == 1 ? shared.first : nil
    }

    /// Only the call input, the system input, or the internal microphone. Never pick a random
    /// connected device (for example a nearby phone) just because the headset disappeared.
    var recordingInputs: [String] {
        var ids = [String]()
        for id in [deviceID, defaultID, builtInID].compactMap({ $0 }) where availableIDs.contains(id) && !ids.contains(id) {
            ids.append(id)
        }
        return ids
    }

    @available(macOS 15, *)
    /// Dictation only needs a busy/idle answer. Enumerate devices and shared routes only when another process owns input.
    static func usedByAnotherProcess() -> Bool {
        guard let processes = try? AudioHardwareSystem.shared.processes else { return current().mayBeInUse }
        for process in processes {
            guard let running = try? process.isRunningInput else { return current().mayBeInUse }
            if running, (try? process.pid) != getpid() { return current().mayBeInUse }
        }
        return false
    }

    @available(macOS 15, *)
    static func current() -> Self {
        let devices = AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified).devices
        let preferred = AVCaptureDevice.default(for: .audio)
        let candidates = devices + [preferred].compactMap { $0 }
        var available = Set(candidates.filter { $0.isConnected && !$0.isSuspended }.map(\.uniqueID))
        var active = Set(candidates.filter(\.isInUseByAnotherApplication).map(\.uniqueID))
        var unknown = false, unidentified = false
        // Call apps may open their input through Core Audio rather than through AVCaptureDevice.
        let processes = try? AudioHardwareSystem.shared.processes
        for process in processes ?? [] {
            guard let running = try? process.isRunningInput else { unknown = true; continue }
            guard running, (try? process.pid) != getpid() else { continue }
            do {
                guard let inputs = inputDevices(of: process), !inputs.isEmpty else { unidentified = true; continue }
                for object in inputs {
                    let device = AudioHardwareDevice(id: object)
                    if try device.classID == kAudioAggregateDeviceClassID {
                        let aggregate = AudioHardwareAggregateDevice(id: object)
                        // A private system-audio tap reads speaker playback. It never opens a microphone.
                        if try aggregate.activeSubdevices.isEmpty, try !aggregate.activeSubtaps.isEmpty { continue }
                    }
                    let id = try device.uid
                    active.insert(id)
                    if let owner = try? device.hogModePID, owner > 0, owner != getpid() { available.remove(id) }
                }
            } catch { unidentified = true }
        }
        let builtIn = candidates.first { UInt32(bitPattern: $0.transportType) == kAudioDeviceTransportTypeBuiltIn }
        return Self(defaultID: preferred?.uniqueID, availableIDs: available, activeIDs: active, unknownActivity: unknown || processes == nil,
                    unidentifiedInput: unidentified, builtInID: builtIn?.uniqueID)
    }

    @available(macOS 15, *)
    private static func inputDevices(of process: AudioHardwareProcess) -> [AudioObjectID]? {
        // AudioHardwareProcess.devices doesn't distinguish input and output. A headset used only for
        // playback must never become our mic when the call is using a different input.
        var property = AudioObjectPropertyAddress(mSelector: kAudioProcessPropertyDevices, mScope: kAudioObjectPropertyScopeInput, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(process.id, &property, 0, nil, &size) == noErr else { return nil }
        guard size > 0 else { return [] }
        let stride = MemoryLayout<AudioObjectID>.stride
        var values = [AudioObjectID](repeating: 0, count: Int(size) / stride)
        guard AudioObjectGetPropertyData(process.id, &property, 0, nil, &size, &values) == noErr else { return nil }
        return Array(values.prefix(Int(size) / stride))
    }
}
