import AVFoundation
import Speech

/// One dictation's line to the speech engine: sound goes in, text comes back.
final class Recognizer: MicrophoneRecognizer, @unchecked Sendable {
    private let analyzer: SpeechAnalyzer
    private let sound: AsyncStream<AnalyzerInput>
    private let transcriber: SpeechTranscriber
    private let update: MicrophoneSession.Update
    private let converter: SpeechBuffers
    private let failed: MicrophoneSession.Failure
    private let feed: AsyncStream<AnalyzerInput>.Continuation
    private let lock = NSLock()   // the microphone's thread converts sound; stopping flushes from another thread
    private var reading: Task<Void, Never>?
    private var starting: Task<Void, Never>?
    private var failure: Error?
    private var closing = false
    private var cancelled = false
    private var fed = false       // true once any sound has reached the engine

    /// The language to listen for and the sound format the engine wants. Looked up once per launch.
    /// The speech model belongs to macOS and is shared by every app; Notch only has to claim the language.
    /// If this Mac does not have the model at all, `fetch` lets macOS download it from Apple.
    static func setup(fetch: Bool) async -> (Locale, AVAudioFormat)? {
        var locale = await SpeechTranscriber.supportedLocale(equivalentTo: .current)
        if locale == nil { locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "en_US")) }
        guard let locale else { return nil }
        let probe = SpeechTranscriber(locale: locale, preset: .progressiveTranscription)
        if await AssetInventory.status(forModules: [probe]) != .installed { _ = try? await AssetInventory.reserve(locale: locale) }
        if fetch, await AssetInventory.status(forModules: [probe]) != .installed {
            try? await AssetInventory.assetInstallationRequest(supporting: [probe])?.downloadAndInstall()
        }
        guard await AssetInventory.status(forModules: [probe]) == .installed,
              let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [probe]) else { return nil }
        return (locale, format)
    }

    /// Load the speech assets ahead of the first buffer. Preparation never opens an audio device.
    final class Prepared {
        let transcriber: SpeechTranscriber
        let analyzer: SpeechAnalyzer
        let format: AVAudioFormat
        let loading: Task<Void, Never>

        init(locale: Locale, format: AVAudioFormat) {
            self.format = format
            transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults, .fastResults], attributeOptions: [])
            analyzer = SpeechAnalyzer(modules: [transcriber], options: .init(priority: .userInitiated, modelRetention: .lingering))
            loading = Task(priority: .userInitiated) { [analyzer] in
                // If preloading fails, ordinary startup can still configure the model from the first input.
                try? await analyzer.prepareToAnalyze(in: format)
            }
        }

        deinit { loading.cancel() }
    }

    private let prepared: Prepared

    init(prepared: Prepared, update: @escaping MicrophoneSession.Update, failed: @escaping MicrophoneSession.Failure) {
        self.prepared = prepared
        transcriber = prepared.transcriber
        analyzer = prepared.analyzer
        converter = SpeechBuffers(format: prepared.format)
        self.failed = failed
        self.update = update
        // Retain at least ten seconds even when the input-only microphone sends 20 ms buffers.
        let (sound, feed) = AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy: .bufferingOldest(500))
        self.feed = feed
        self.sound = sound
    }

    private func startListening() {
        // A decoder failure closes the feed immediately and is reported through the same path as a local model.
        reading = Task { [weak self, transcriber, update] in
            do { for try await result in transcriber.results { await update(String(result.text.characters), result.isFinal) } } catch {
                self?.record(error, message: "the speech engine failed while listening")
            }
        }
        starting = Task { [weak self, analyzer, sound, loading = prepared.loading] in
            await loading.value
            guard !Task.isCancelled else { return }
            do { try await analyzer.start(inputSequence: sound) } catch {
                self?.record(error, message: "the speech engine would not start")
            }
        }
    }

    /// The next piece of sound from the microphone. Called on the microphone's thread.
    func hear(_ sound: AVAudioPCMBuffer) {
        do {
            try lock.withLock {
                guard !closing, failure == nil else { return }
                try convert(sound)
            }
        } catch { record(error, message: "the microphone audio could not be converted") }
    }

    private func record(_ error: Error, message: StaticString) {
        guard !(error is CancellationError) else { return }
        let notify = lock.withLock { () -> Bool in
            guard failure == nil, !cancelled else { return false }
            failure = error
            feed.finish()
            return !closing
        }
        if notify {
            Log.failed(.dictation, message, error: error)
            Task { @MainActor [failed] in failed(error) }
        }
    }

    func finish() async throws {
        let finalize = lock.withLock { () -> Bool in
            closing = true
            defer { feed.finish() }
            guard fed, failure == nil, !cancelled else { return false }
            do { try convert(nil); return true }
            catch { failure = error; return false }
        }
        if finalize {
            // Keep the deadline in effect while awaiting the final text as well as the analyzer.
            let timeout = Task { [weak self, analyzer, reading] in
                do { try await Task.sleep(for: .seconds(3)) } catch { return }
                self?.prepared.loading.cancel()
                self?.starting?.cancel()
                self?.record(Scribe.Failure.said("Speech engine timed out"), message: "the speech engine timed out while finishing")
                reading?.cancel()
                await analyzer.cancelAndFinishNow()
            }
            defer { timeout.cancel() }
            await starting?.value
            do { try await analyzer.finalizeAndFinishThroughEndOfInput() } catch {
                record(error, message: "the speech engine would not finish")
                reading?.cancel()
            }
            await reading?.value
        } else if starting != nil {
            // Once the analyzer has received input, cancel a failed stream and release its reader.
            starting?.cancel()
            reading?.cancel()
            await analyzer.cancelAndFinishNow()
            await reading?.value
        }
        if let error = lock.withLock({ failure }) { throw error }
    }

    @discardableResult func cancel() -> Task<Void, Never> {
        lock.withLock { cancelled = true; closing = true; feed.finish() }
        prepared.loading.cancel()
        starting?.cancel()
        reading?.cancel()
        return Task { [analyzer, starting, reading] in
            guard starting != nil else { return }
            await analyzer.cancelAndFinishNow()
            await starting?.value
            await reading?.value
        }
    }

    /// The same converter used by file models flushes its previous input format before a device switch.
    private func convert(_ buffer: AVAudioPCMBuffer?) throws {
        try converter.convert(buffer) { piece in
            switch feed.yield(AnalyzerInput(buffer: piece)) {
            case .enqueued:
                if !fed { fed = true; startListening() }
            case .dropped: throw Scribe.Failure.said("Speech engine fell behind")
            case .terminated: throw Scribe.Failure.said("Speech engine stopped listening")
            @unknown default: throw CocoaError(.featureUnsupported)
            }
        }
    }
}
