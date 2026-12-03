import AVFoundation

/// One microphone tap for the whole dictation. Each buffer goes to exactly one decoder.
@MainActor final class MicrophoneSession {
    typealias Update = LocalDictation.Update
    typealias Failure = @MainActor @Sendable (Error) -> Void
    typealias Factory = (@escaping Update, @escaping Failure) throws -> any MicrophoneRecognizer

    // The tap calls synchronously with a borrowed buffer. A swap waits for any in-flight hear to return.
    private final class Input: @unchecked Sendable {
        private let lock = NSLock()
        private var decoder: (any MicrophoneRecognizer)?
        func set(_ next: (any MicrophoneRecognizer)?) { lock.withLock { decoder = next } }
        func hear(_ buffer: AVAudioPCMBuffer) { lock.withLock { decoder?.hear(buffer) } }
    }

    private final class Part {
        var decoder: (any MicrophoneRecognizer)?
        var finals: [String] = []
        var guess: String?
        var previewShown = false
        var joinsPrevious = true
        var ended = false
        var draining: Task<Void, Error>?
    }

    private let input = Input()
    private let update: Update
    private let failed: Failure
    private let retiredFailed: Failure
    private var parts: [Part] = []
    private var previousCharacter: Character?
    private var closed = false
    private var cancelled = false
    private var retiredFailure: Error?
    private(set) var changedModel = false

    init(update: @escaping Update, failed: @escaping Failure, retiredFailed: @escaping Failure) {
        self.update = update
        self.failed = failed
        self.retiredFailed = retiredFailed
    }

    func use(_ make: Factory) throws {
        guard !closed else { throw CancellationError() }
        let part = Part()
        let decoder = try make({ [weak self, weak part] text, final in
            guard let self, let part, !part.ended else { return }
            if final { part.finals.append(text); part.guess = nil }
            else { part.guess = text; part.previewShown = false }
            self.publish()
        }, { [weak self, weak part] error in
            guard let self, let part, part === self.parts.last, !self.closed else { return }
            self.failed(error)
        })
        let previous = parts.last
        part.decoder = decoder
        parts.append(part)
        input.set(decoder)
        if let previous {
            changedModel = true
            drain(previous, retiring: true)
        }
    }

    nonisolated func hear(_ buffer: AVAudioPCMBuffer) { input.hear(buffer) }

    private func drain(_ part: Part, retiring: Bool) {
        part.draining = Task {
            defer { part.ended = true; part.decoder = nil; part.draining = nil; publish() }
            do { try await part.decoder?.finish() }
            catch {
                if retiring {
                    if !Task.isCancelled { retiredFailure = error; retiredFailed(error) }
                } else { throw error }
            }
        }
    }

    /// A faster replacement can produce words before its predecessor finishes. Publish in capture order,
    /// including the last available Apple preview if it closes without a final revision.
    private func publish() {
        while let part = parts.first {
            for final in part.finals { emit(final, from: part, final: true) }
            part.finals.removeAll(keepingCapacity: true)
            if let guess = part.guess, part.ended || !part.previewShown {
                emit(guess, from: part, final: part.ended)
                part.previewShown = true
            }
            guard part.ended else { return }
            parts.removeFirst()
        }
    }

    private func emit(_ text: String, from part: Part, final: Bool) {
        let needsSpace = part.joinsPrevious && previousCharacter?.isWhitespace == false
            && text.first.map { !$0.isWhitespace && !$0.isPunctuation } == true
        update(needsSpace ? " " + text : text, final)
        if final, let last = text.last { previousCharacter = last; part.joinsPrevious = false }
    }

    func finish() async throws {
        guard !closed, let last = parts.last else { throw CancellationError() }
        closed = true
        input.set(nil)
        drain(last, retiring: false)
        let tasks = parts.compactMap(\.draining)
        for task in tasks { try await task.value }
        if cancelled { throw CancellationError() }
        try Task.checkCancellation()
        if let retiredFailure { throw retiredFailure }
    }

    @discardableResult func cancel() -> Task<Void, Never> {
        cancelled = true
        closed = true
        input.set(nil)
        let abandoned = parts
        parts.removeAll()
        let cleanups = abandoned.compactMap { part in
            part.ended = true
            part.draining?.cancel()
            return part.decoder?.cancel()
        }
        return Task { for cleanup in cleanups { await cleanup.value } }
    }
}
