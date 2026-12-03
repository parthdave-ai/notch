import CoreAudio
import Foundation

/// Silences the Mac's own sound while you dictate, so the microphone hears only you, and gives it
/// back afterwards. Sound that was already off stays off, and an output that has no mute is left alone.
/// Not used while the Mac's sound is being heard too: that sound must stay on.
/// While the sound is off, the settings also hold a note of which output it is, so that if Notch stops
/// without giving the sound back (a crash, a forced quit), its next launch does: see `recover`.
enum Quiet {
    private static var silenced = false   // this session owns at least one of the saved mutes
    private static var mute = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)

    @discardableResult static func begin() -> Bool {
        guard UserDefaults.standard.bool(forKey: Prefs.hush) else { return false }
        var device = AudioDeviceID(0), muted: UInt32 = 0, size = UInt32(MemoryLayout<UInt32>.size)   // a device's number and its mute are both 32 bits
        var which = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &which, 0, nil, &size, &device) == noErr,
              AudioObjectGetPropertyData(device, &mute, 0, nil, &size, &muted) == noErr else { return false }
        // The note is written before the sound goes off, so a crash at any moment after this is put right at the next launch.
        // It holds the output's UID: the name macOS keeps for it across restarts, unlike its number.
        var uid: Unmanaged<CFString>?, uidSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var name = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceUID, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(device, &name, 0, nil, &uidSize, &uid) == noErr, let uid else { return false }
        let output = uid.takeRetainedValue() as String, pending = savedOutputs(in: .standard)
        if muted != 0 {
            // Preserve an existing user mute. A saved mute belongs to Notch, including on a
            // reconnected device. Restore all such outputs together when the session ends.
            if pending.contains(output) { silenced = true }
            return true
        }
        save(pending.contains(output) ? pending : pending + [output], in: .standard)
        muted = 1
        if AudioObjectSetPropertyData(device, &mute, 0, nil, size, &muted) == noErr {
            silenced = true
            return true
        }
        save(pending, in: .standard)
        return false
    }

    static func end() {
        guard silenced else { return }
        silenced = false
        recover()
    }

    private static func savedOutputs(in defaults: UserDefaults) -> [String] {
        if let list = defaults.stringArray(forKey: Prefs.mutedOutput) { return list }
        return defaults.string(forKey: Prefs.mutedOutput).map { [$0] } ?? []
    }

    private static func save(_ outputs: [String], in defaults: UserDefaults) {
        if outputs.isEmpty { defaults.removeObject(forKey: Prefs.mutedOutput) }
        else if outputs.count == 1 { defaults.set(outputs[0], forKey: Prefs.mutedOutput) }
        else { defaults.set(outputs, forKey: Prefs.mutedOutput) }
    }

    /// A disconnected output stays on the list while other devices can be muted and restored.
    static func recover(in defaults: UserDefaults = .standard, restore: (String) -> Bool = restoreOutput) {
        guard !silenced else { return }
        let pending = savedOutputs(in: defaults)
        guard !pending.isEmpty else { return }
        let remaining = pending.filter { !restore($0) }
        if remaining != pending { save(remaining, in: defaults) }
    }

    /// Resolve the saved UID even if a device received a different number when reconnected.
    private static func restoreOutput(_ uid: String) -> Bool {
        var device = AudioDeviceID(0), muted: UInt32 = 0, size = UInt32(MemoryLayout<UInt32>.size)
        var find = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslateUIDToDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        let found = withUnsafePointer(to: uid as CFString) {   // macOS looks up the output's current number from its UID
            AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &find, UInt32(MemoryLayout<CFString>.size), $0, &size, &device)
        }
        guard found == noErr, device != kAudioObjectUnknown,
              AudioObjectGetPropertyData(device, &mute, 0, nil, &size, &muted) == noErr else { return false }
        if muted != 0 {
            muted = 0
            guard AudioObjectSetPropertyData(device, &mute, 0, nil, size, &muted) == noErr else { return false }
        }
        return true
    }
}
