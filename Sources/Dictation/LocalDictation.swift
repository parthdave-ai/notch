import AVFoundation
import Darwin

/// Local file models hear the same cleaned and mixed buffers as Apple. A pause can start decoding
/// while the microphone stays open. STOP flushes the last phrase. Only one decoder runs per session.
final class LocalDictation: MicrophoneRecognizer, @unchecked Sendable {
    typealias Update = @MainActor @Sendable (String, Bool) -> Void
    private let lock = NSLock()
    private let converter = SpeechBuffers(format: AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1)!)
    private let input: AsyncThrowingStream<AVAudioPCMBuffer, Error>.Continuation
    private let worker: Task<Void, Error>
    private let directory: URL
    private var closed = false

    private static var root: URL { FileManager.default.temporaryDirectory.appending(path: "local.notch.dictation") }

    /// Remove audio left by a process that crashed, without touching a live session or another user's files.
    static func recover() {
        let entries = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        for entry in entries {
            let parts = entry.lastPathComponent.split(separator: "-", maxSplits: 1)
            guard parts.count == 2, let pid = pid_t(parts[0]), pid > 0, UUID(uuidString: String(parts[1])) != nil,
                  kill(pid, 0) == -1, errno == ESRCH else { continue }
            try? FileManager.default.removeItem(at: entry)
        }
    }

    init(provider: any RecordingTranscriber, update: @escaping Update, failed: @escaping @MainActor @Sendable (Error) -> Void) throws {
        try FileManager.default.createDirectory(at: Self.root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        directory = Self.root.appending(path: String(getpid()) + "-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let (buffers, input) = AsyncThrowingStream<AVAudioPCMBuffer, Error>.makeStream(bufferingPolicy: .bufferingOldest(100))
        self.input = input
        worker = Task.detached(priority: .userInitiated) { [directory] in
            defer { try? FileManager.default.removeItem(at: directory) }
            do {
                let (files, output) = AsyncThrowingStream<URL, Error>.makeStream()
                try await withThrowingTaskGroup(of: Void.self) { group in
                    group.addTask {
                        do {
                            try await Self.write(buffers, to: directory, output: output)
                            output.finish()
                        } catch {
                            output.finish(throwing: error)
                            throw error
                        }
                    }
                    group.addTask {
                        var delivered = false
                        for try await file in files {
                            defer { try? FileManager.default.removeItem(at: file) }
                            try Task.checkCancellation()
                            let result = try await provider.transcribeMicrophonePCM(file)
                            try Task.checkCancellation()
                            let text = result.fullText.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !text.isEmpty {
                                await update((delivered ? " " : "") + text, true)
                                delivered = true
                            }
                        }
                    }
                    while try await group.next() != nil {}
                }
                try Task.checkCancellation()
            } catch {
                if !Task.isCancelled, !(error is CancellationError) { await failed(error) }
                throw error
            }
        }
    }

    func hear(_ sound: AVAudioPCMBuffer) {
        lock.withLock {
            guard !closed else { return }
            do { try converter.convert(sound, yield: enqueue) }
            catch { closed = true; input.finish(throwing: error) }
        }
    }

    private func enqueue(_ buffer: AVAudioPCMBuffer) {
        if case .dropped = input.yield(buffer) {
            closed = true
            input.finish(throwing: Scribe.Failure.said("Microphone audio arrived faster than it could be saved"))
        }
    }

    func finish() async throws {
        lock.withLock {
            guard !closed else { return }
            do { try converter.convert(nil, yield: enqueue); input.finish() }
            catch { input.finish(throwing: error) }
            closed = true
        }
        try await worker.value
    }

    @discardableResult func cancel() -> Task<Void, Never> {
        worker.cancel()
        lock.withLock { closed = true; input.finish(throwing: CancellationError()) }
        // The worker removes its directory after both the writer and the decoder have exited.
        return Task { [worker] in _ = await worker.result }
    }

    private static func write(_ buffers: AsyncThrowingStream<AVAudioPCMBuffer, Error>, to directory: URL,
                              output: AsyncThrowingStream<URL, Error>.Continuation) async throws {
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16000,
                                       AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false]
        var file: AVAudioFile?, frames = 0, quiet = 0, heardVoice = false
        func seal() {
            guard let url = file?.url else { return }
            file = nil   // finish the WAV header before the decoder opens the file
            output.yield(url)
            frames = 0; quiet = 0; heardVoice = false
        }
        for try await buffer in buffers {
            try Task.checkCancellation()
            let count = Int(buffer.frameLength)
            guard count > 0, let samples = buffer.floatChannelData?[0] else { continue }
            let values = UnsafeBufferPointer(start: samples, count: count)
            if file == nil {
                guard values.contains(where: { abs($0) > 0.0001 }) else { continue }
                let url = directory.appending(path: UUID().uuidString + ".wav")
                file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
            }
            try file?.write(from: buffer)
            frames += count
            if values.contains(where: { abs($0) > 0.006 }) { heardVoice = true; quiet = 0 }
            else { quiet += count }
            // A clear 1.2 s pause ends even a short phrase. Longer phrases can use a shorter 0.6 s pause.
            // A low background hiss alone keeps the original, less frequent decoding cadence.
            if (heardVoice && quiet >= 19200) || (frames >= 128000 && quiet >= 9600) { seal() }
        }
        try Task.checkCancellation()
        seal()
    }
}
