import AppKit

/// Shared by every placement from one physical gesture, including desktop fill followed by full screen.
@MainActor final class SnapHaptic {
    private var landed = false
    nonisolated init() {}

    func confirm(enabled: Bool = UserDefaults.standard.bool(forKey: Prefs.snapHaptics),
                 perform: () -> Void = { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }) {
        guard !landed else { return }
        landed = true
        if enabled { perform() }
    }
}
