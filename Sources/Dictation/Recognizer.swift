import AVFoundation
import Speech

/// One dictation's line to the speech engine: sound goes in, text comes back.
final class Recognizer: MicrophoneRecognizer, @unchecked Sendable {
    private let analyzer: SpeechAnalyzer
    private let sound: AsyncStream<AnalyzerInput>
    private let transcriber: Module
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

    enum Engine { case dictation, speech }
    struct Configuration {
        let locale: Locale
        let format: AVAudioFormat
        let engine: Engine
    }
    enum Module {
        case dictation(DictationTranscriber), speech(SpeechTranscriber)

        init(engine: Engine, locale: Locale) {
            switch engine {
            case .dictation: self = .dictation(DictationTranscriber(locale: locale, preset: .progressiveLongDictation))
            case .speech: self = .speech(SpeechTranscriber(locale: locale, preset: .progressiveTranscription))
            }
        }
        var speechModule: any SpeechModule {
            switch self { case .dictation(let module): module; case .speech(let module): module }
        }
        func read(_ update: MicrophoneSession.Update) async throws {
            switch self {
            case .dictation(let module):
                for try await result in module.results { await update(String(result.text.characters), result.isFinal) }
            case .speech(let module):
                for try await result in module.results { await update(String(result.text.characters), result.isFinal) }
            }
        }
    }

    /// Prefer an installed dictation model in the user's language. Install assets only when that language has no ready engine.
    static func setup(fetch: Bool) async -> Configuration? {
        for language in [Locale.current, Locale(identifier: "en_US")] {
            var candidates: [(Engine, Locale, Module)] = []
            for engine in [Engine.dictation, .speech] {
                let locale = engine == .dictation ? await DictationTranscriber.supportedLocale(equivalentTo: language)
                                                   : await SpeechTranscriber.supportedLocale(equivalentTo: language)
                guard let locale else { continue }
                let module = Module(engine: engine, locale: locale)
                let modules = [module.speechModule]
                if await AssetInventory.status(forModules: modules) != .installed { _ = try? await AssetInventory.reserve(locale: locale) }
                if await AssetInventory.status(forModules: modules) == .installed,
                   let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: modules) {
                    return Configuration(locale: locale, format: format, engine: engine)
                }
                candidates.append((engine, locale, module))
            }
            if fetch {
                for (engine, locale, module) in candidates {
                    guard !Task.isCancelled else { return nil }
                    let modules = [module.speechModule]
                    try? await AssetInventory.assetInstallationRequest(supporting: modules)?.downloadAndInstall()
                    if await AssetInventory.status(forModules: modules) == .installed,
                       let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: modules) {
                        return Configuration(locale: locale, format: format, engine: engine)
                    }
                }
            }
        }
        return nil
    }

    /// Load the speech assets ahead of the first buffer. Preparation never opens an audio device.
    final class Prepared {
        let transcriber: Module
        let analyzer: SpeechAnalyzer
        let format: AVAudioFormat
        let loading: Task<Void, Never>

        init(_ configuration: Configuration) {
            let format = configuration.format
            self.format = format
            transcriber = Module(engine: configuration.engine, locale: configuration.locale)
            analyzer = SpeechAnalyzer(modules: [transcriber.speechModule], options: .init(priority: .userInitiated, modelRetention: .lingering))
            loading = Task(priority: .userInitiated) { [analyzer] in
                // If preloading fails, ordinary startup can still configure the model from the first input.
                try? await analyzer.prepareToAnalyze(in: format)
            }
        }

        deinit { loading.cancel() }
    }

    private let prepared: Prepared

    init(prepared: Prepared, update: @escaping MicrophoneSession.Update, failed: @escaping MicrophoneSession.Failure, bufferLimit: Int = 500) {
        self.prepared = prepared
        transcriber = prepared.transcriber
        analyzer = prepared.analyzer
        converter = SpeechBuffers(format: prepared.format)
        self.failed = failed
        self.update = update
        // Retain at least ten seconds even when the input-only microphone sends 20 ms buffers.
        let (sound, feed) = AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy: .bufferingOldest(bufferLimit))
        self.feed = feed
        self.sound = sound
        startListening()
    }

    private func startListening() {
        // A decoder failure closes the feed immediately and is reported through the same path as a local model.
        reading = Task { [weak self, transcriber, update] in
            do { try await transcriber.read(update) } catch {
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
                fed = true
            case .dropped: throw Scribe.Failure.said("Speech engine fell behind")
            case .terminated: throw Scribe.Failure.said("Speech engine stopped listening")
            @unknown default: throw CocoaError(.featureUnsupported)
            }
        }
    }
}

/// On a cold launch the microphone can beat locale discovery or an Apple asset installation.
/// Own the opening PCM in memory and replay it in order, including when Stop arrives before setup finishes.
final class PreparingAppleSpeech: MicrophoneRecognizer, @unchecked Sendable {
    private let lock = NSLock()
    private let buffers = SpeechBuffers(format: AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)!)
    private let feed: AsyncThrowingStream<AVAudioPCMBuffer, Error>.Continuation
    private let worker: Task<Void, Error>
    private let failed: MicrophoneSession.Failure
    private var closed = false

    init(prepare: @escaping @MainActor @Sendable () async throws -> Recognizer.Prepared,
         update: @escaping MicrophoneSession.Update, failed: @escaping MicrophoneSession.Failure) {
        let (stream, feed) = AsyncThrowingStream<AVAudioPCMBuffer, Error>.makeStream(bufferingPolicy: .bufferingOldest(3000))
        self.feed = feed
        self.failed = failed
        worker = Task {
            do {
                let prepared = try await prepare()
                try Task.checkCancellation()
                let decoder = Recognizer(prepared: prepared, update: update, failed: failed, bufferLimit: 3500)
                do {
                    for try await piece in stream {
                        try Task.checkCancellation()
                        decoder.hear(piece)
                    }
                    try Task.checkCancellation()
                    try await decoder.finish()
                } catch { await decoder.cancel().value; throw error }
            } catch {
                if !Task.isCancelled { await failed(error) }
                throw error
            }
        }
    }

    func hear(_ buffer: AVAudioPCMBuffer) {
        lock.withLock {
            guard !closed else { return }
            do { try enqueue(buffer) }
            catch {
                closed = true
                feed.finish(throwing: error)
                worker.cancel()
                Task { @MainActor [failed] in failed(error) }
            }
        }
    }

    private func enqueue(_ buffer: AVAudioPCMBuffer?) throws {
        try buffers.convert(buffer) { piece in
            if case .dropped = feed.yield(piece) { throw Scribe.Failure.said("Apple Speech took too long to get ready") }
        }
    }

    func finish() async throws {
        lock.withLock {
            guard !closed else { return }
            closed = true
            do { try enqueue(nil); feed.finish() } catch { feed.finish(throwing: error) }
        }
        try await worker.value
    }

    @discardableResult func cancel() -> Task<Void, Never> {
        lock.withLock { closed = true; feed.finish() }
        worker.cancel()
        return Task { _ = await worker.result }
    }
}
