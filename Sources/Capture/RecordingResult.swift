import Foundation
import Observation

/// The app must finish accepted exports even if their result cards have already disappeared.
@MainActor final class RecordingFileWork {
    private var tasks: [UUID: Task<Void, Never>] = [:]
    private(set) var finishingForQuit = false
    var hasPending: Bool { !tasks.isEmpty }

    @discardableResult func start(_ work: @escaping @MainActor () async -> Void) -> Task<Void, Never>? {
        guard !finishingForQuit else { return nil }
        let id = UUID()
        let task = Task {
            defer { tasks.removeValue(forKey: id) }
            await work()
        }
        tasks[id] = task
        return task
    }

    func finishForQuit(dismiss: () -> Void = {}) async {
        finishingForQuit = true
        dismiss()
        for task in Array(tasks.values) { await task.value }
    }
}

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
    private let files: RecordingFileWork

    init(files: RecordingFileWork) { self.files = files }

    convenience init() { self.init(files: RecordingFileWork()) }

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
        guard !files.finishingForQuit, !busy, compressed == nil else { return }
        notice = nil
        pasteHint = false
        more = false
        fraction = 0
        began = Date()
        generation += 1
        let number = generation
        job = files.start {
            let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Compressing recording")
            defer { ProcessInfo.processInfo.endActivity(activity) }
            do {
                let copy = try await encode { value in
                    guard self.generation == number, value.isFinite else { return }
                    self.fraction = min(max(value, 0), 1)
                }
                guard self.generation == number else { return }
                self.compressed = copy
                self.feedback(copy == nil ? "No smaller copy made" : "Smaller copy ready")
            } catch {
                guard self.generation == number else { return }
                self.feedback("Compression failed")
                failed(error)
            }
            self.job = nil
        }
    }

    func saveCopy(from source: URL, to destination: URL) {
        guard !files.finishingForQuit else { saving = false; return }
        saving = true
        feedback("Saving copy…")
        files.start {
            defer { self.saving = false }
            do {
                try await Task.detached(priority: .utility) { try RecordingCopy.write(from: source, to: destination) }.value
                self.feedback("Saved to " + destination.deletingLastPathComponent().lastPathComponent)
            } catch { self.feedback("Couldn’t save copy") }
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
