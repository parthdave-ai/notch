import CoreGraphics
import os

/// Tracks an input tap's requested state across its callback thread and Settings.
/// A timeout that arrives after disabling the feature cannot re-enable the tap.
final class TapRecovery {
    private struct State {
        var requested = false
        var tripped = false
        var timeouts: [Double] = []
    }
    static let maxTimeouts = 4
    static let window = 10.0
    private let state = OSAllocatedUnfairLock(initialState: State())

    var tripped: Bool { state.withLock { $0.tripped } }
    var requested: Bool { state.withLock { $0.requested } }

    func start(explicit: Bool) -> Bool {
        state.withLock { state in
            if explicit { state.tripped = false; state.timeouts.removeAll() }
            guard !state.tripped else { return false }
            state.requested = true
            return true
        }
    }

    func stop() { state.withLock { $0.requested = false } }

    enum Result { case ignored, retried, tripped }

    func timedOut(at time: Double, retry: () -> Void) -> Result {
        state.withLock { state in
            guard state.requested, !state.tripped else { return .ignored }
            state.timeouts.removeAll { time - $0 > Self.window }
            state.timeouts.append(time)
            guard state.timeouts.count <= Self.maxTimeouts else {
                state.tripped = true
                state.requested = false
                return .tripped
            }
            retry()
            return .retried
        }
    }
}

/// Pure state machine for Caps Lock as a hyper key (F18 down adds ⌃⌥⇧⌘ to other keys).
/// Kept free of Mach ports, WindowServer IPC, and IOHID so stuck-key recovery across Secure Event Input,
/// missed key-ups, and repeated timeouts can be tested directly without permissions.
struct HyperState {
    enum Action: Equatable {
        case pass              // pass the event through untouched
        case swallow           // swallow F18 itself
        case addHyper          // attach ⌃⌥⇧⌘ to the event and pass through
    }

    private(set) var held = false
    private var lastF18 = 0.0           // timestamp of the most recent F18 keyDown (initial or auto-repeat)

    /// Maximum seconds since the last F18 keyDown before a stranded `held` state auto-expires.
    /// Crucially, non-F18 keys never extend `lastF18`, so even continuous typing after a lost F18 keyUp
    /// recovers automatically in a few seconds instead of staying stuck until the user stops typing.
    static let maxIdleHold = 3.5

    mutating func reset() {
        held = false
        lastF18 = 0
    }

    mutating func expireHold(now: Double, secureInput: Bool) {
        if held, secureInput || now - lastF18 > Self.maxIdleHold { reset() }
    }

    /// Decides what to do for one keyboard tap event.
    /// `secureInput` reflects `IsSecureEventInputEnabled()`: while Secure Input is active, macOS withholds
    /// keyUps from event taps, so `held` is never latched across a secure field.
    mutating func handle(
        type: CGEventType,
        keyCode: Int64,
        f18KeyCode: Int64,
        now: Double,
        secureInput: Bool = false
    ) -> Action {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            reset()
            return .pass
        }
        if secureInput {
            reset()
            return keyCode == f18KeyCode ? .swallow : .pass
        }
        if keyCode == f18KeyCode {
            if type == .keyDown {
                held = true
                lastF18 = now
            } else if type == .keyUp {
                reset()
            }
            return .swallow
        }
        expireHold(now: now, secureInput: false)
        return held ? .addHyper : .pass
    }
}
