import Foundation
import CoreMedia

/// Confined to the sample queue. A replacement takes over at its first usable buffer,
/// so a slow or failed connection doesn't silence the input that's already working.
struct MicrophoneRoute {
    struct Attempt: Equatable {
        let id: String
        let token = UUID()
    }

    private(set) var active: Attempt?
    private(set) var pending: Attempt?
    private var opened = ContinuousClock.now
    private var lastSample = ContinuousClock.now
    private var failedAt: [String: ContinuousClock.Instant] = [:]

    func owns(_ attempt: Attempt) -> Bool { attempt == active || attempt == pending }

    mutating func failed(_ attempt: Attempt, at now: ContinuousClock.Instant = .now) {
        guard owns(attempt) else { return }
        failedAt[attempt.id] = now
        if pending == attempt { pending = nil }
        if active == attempt { active = nil }
    }

    mutating func reconcile(_ devices: RecordingMicrophone, at now: ContinuousClock.Instant = .now) -> Attempt? {
        failedAt = failedAt.filter { devices.availableIDs.contains($0.key) && $0.value.duration(to: now) < .seconds(3) }
        if let active {
            if !devices.availableIDs.contains(active.id) { self.active = nil }
            else if lastSample.duration(to: now) >= .seconds(1) { failed(active, at: now) }
        }
        if let pending {
            if !devices.availableIDs.contains(pending.id) { self.pending = nil }
            else if opened.duration(to: now) >= .seconds(2) { failed(pending, at: now) }
        }
        let choices = devices.recordingInputs
        var target = choices.first { failedAt[$0] == nil }
        // Reopen a lone stalled input promptly, but rate-limit devices that refuse to open.
        if target == nil, active == nil, let id = choices.first, let failed = failedAt[id],
           failed.duration(to: now) >= .seconds(1) { target = id }
        guard let target, active?.id != target else { pending = nil; return nil }
        guard pending?.id != target else { return nil }
        let next = Attempt(id: target)
        pending = next
        opened = now
        return next
    }

    /// Old callbacks can arrive even after the same hardware has been opened again.
    mutating func accept(_ attempt: Attempt, at now: ContinuousClock.Instant = .now) -> Bool {
        guard owns(attempt) else { return false }
        active = attempt
        if attempt == pending { pending = nil }
        failedAt[attempt.id] = nil
        lastSample = now
        return true
    }
}

/// Each capture session has its own clock. Prefer its Core Media conversion, with
/// one fallback anchor for a device reporting a relative origin during warm-up.
struct MicrophoneClock {
    private var offset: CMTime?
    private var previous: CMTime?

    mutating func hostTime(_ time: CMTime, duration: CMTime, now: CMTime) -> CMTime? {
        guard time.isNumeric else { return nil }
        let delta = now - time
        if offset == nil {
            let length = duration.isNumeric ? duration : .zero
            offset = abs(delta.seconds) > 0.3 ? delta - length : .zero
        }
        let aligned = time + (offset ?? .zero)
        // Frozen or stale timestamps would make the meter move while the mixer
        // discards every packet. Let the input watchdog reopen that device.
        guard abs((now - aligned).seconds) < 0.3, previous.map({ aligned > $0 }) ?? true else { return nil }
        previous = aligned
        return aligned
    }
}
