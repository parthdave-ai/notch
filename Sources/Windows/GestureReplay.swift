/// Marks a replayed input prefix so native events can pass directly once the last posted sample crosses the HID tap.
struct GestureReplay {
    private static let prefix: Int64 = 0x4E6F_7463
    private var sequence: UInt32 = 0
    private var pending: Int64?

    mutating func next() -> Int64 {
        sequence &+= 1
        let mark = (Self.prefix << 32) | Int64(sequence)
        pending = mark
        return mark
    }

    static func isMarked(_ mark: Int64) -> Bool { (mark >> 32) == prefix }

    mutating func crossed(_ mark: Int64) -> Bool {
        guard pending == mark else { return false }
        pending = nil
        return true
    }
}

/// The inertial tail belongs to the gesture that generated it, even if macOS delivers it late.
/// A fresh physical input releases ownership if the old momentum end was lost.
struct SnapMomentum {
    var captured = false

    mutating func consumes(_ glide: Int64, phase: Int64, unphasedMovement: @autoclosure () -> Bool) -> Bool {
        guard captured else { return false }
        if phase == EventCodes.scrollMayBegin || phase == EventCodes.scrollBegan ||
            (phase == 0 && glide == EventCodes.glideNone && unphasedMovement()) {
            captured = false
            return false
        }
        guard glide != EventCodes.glideNone else { return false }
        if glide == EventCodes.glideEnd { captured = false }
        return true
    }
}
