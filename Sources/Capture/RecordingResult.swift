import Foundation
import Observation

/// One recording's actions own their work even if its notification has been dismissed or replaced.
@MainActor @Observable final class RecordingResult {
    typealias Copy = (file: URL, bytes: Int)
    typealias Progress = @MainActor (Double) -> Void

    private(set) var compressed: Copy?
    private(set) var fraction = 0.0
    private(set) var began = Date()
    private(set) var notice: String?
    private(set) var pasteHint = false
    private(set) var countdownID = 0
    var more = false
    var saving = false
    private(set) var job: Task<Void, Never>?
    @ObservationIgnored private var generation = 0

    var busy: Bool { job != nil || saving }
    // Only a live operation holds the notification. An open menu gives extra reading time.
    var dismissAfter: Double? { busy ? nil : more ? 12 : 6 }

    func restartCountdown() { countdownID += 1 }

    func feedback(_ message: String, paste: Bool = false) {
        notice = message
        pasteHint = paste
        more = false
        restartCountdown()
    }

    func compress(_ encode: @escaping (@escaping Progress) async throws -> Copy?, failed: @escaping (Error) -> Void) {
        guard !busy, compressed == nil else { return }
        notice = nil
        pasteHint = false
        more = false
        fraction = 0
        began = Date()
        generation += 1
        let number = generation
        job = Task {
            let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Compressing recording")
            defer { ProcessInfo.processInfo.endActivity(activity) }
            do {
                let copy = try await encode { value in
                    guard self.generation == number, value.isFinite else { return }
                    self.fraction = min(max(value, 0), 1)
                }
                guard generation == number else { return }
                compressed = copy
                feedback(copy == nil ? "No smaller copy made" : "Smaller copy ready")
            } catch {
                guard generation == number else { return }
                feedback("Compression failed")
                failed(error)
            }
            job = nil
        }
    }

    func cancelCompression() {
        guard let job else { return }
        generation += 1
        job.cancel()
        self.job = nil
        feedback("Compression canceled")
    }
}
