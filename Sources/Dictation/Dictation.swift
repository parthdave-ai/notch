import AppKit
import AVFoundation
import os

/// One word of what was heard.
struct Word {
    let text: String
    let length: Int   // its characters, counted once, so wrapping lines is plain arithmetic
}

/// Dictation: listens on the microphone, turns speech into text on this Mac, and when you stop puts
/// the text on the clipboard and into the text box you are in. The microphone keeps running across model changes.
@MainActor @Observable final class Dictation {
    private(set) var modelName = "Apple Dictation"
    private(set) var finishingModel: String?
    private(set) var activeModel: DictationModel = .apple
    var usesLocalModel: Bool { activeModel != .apple }
    @ObservationIgnored private var preparingSwitch: Task<Void, Never>?
    @ObservationIgnored private var sessionID = UUID()
    @ObservationIgnored private var finishingSession: MicrophoneSession?
    @ObservationIgnored private var cleanups: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var shuttingDown = false
    var usingInput: Bool { preparingStart != nil || needsShutdownWait }
    var needsShutdownWait: Bool { recognizer != nil || finishingSession != nil || !cleanups.isEmpty }
    private var selected: DictationModel { DictationModel(saved: UserDefaults.standard.string(forKey: Prefs.dictationModel)) }

    var started: Date?    // includes microphone setup; nil when not dictating
    @ObservationIgnored private var inputRequestedAt = Double.infinity
    var receivingAudio: Bool { started != nil && loudness.heard(since: inputRequestedAt) }
    var copied: Int?      // the word count the notch shows after a stop; nil again two seconds later
    var done = false      // the text really is on the clipboard
    var pasted: Bool? = false    // nil when the paste was sent to an editor that did not expose its text field
    private(set) var words: [Word] = []

    @ObservationIgnored let loudness = Loudness()
    @ObservationIgnored var say: (String) -> Void = { _ in }        // shows a short line under the notch, e.g. why it could not start
    @ObservationIgnored private var ready: Recognizer.Configuration?   // what the recogniser needs, found at launch
    @ObservationIgnored private var discovery: Task<Void, Never>?
    @ObservationIgnored private var discoveryWaiters: [UUID: CheckedContinuation<Recognizer.Configuration?, Never>] = [:]
    @ObservationIgnored private var preparedApple: Recognizer.Prepared?
    @ObservationIgnored private var restartRequested = false
    @ObservationIgnored private var recognizer: MicrophoneSession?
    @ObservationIgnored private var engine: AVAudioEngine?            // owned only while dictating
    @ObservationIgnored private var watching: NSObjectProtocol?       // tells when `engine` stopped because its microphone changed
    @ObservationIgnored private var recovery = MicrophoneRecovery()
    @ObservationIgnored private var cleaned = 0.0                     // when `engine` last had its cleaning switched on or off: macOS then says its microphone changed, which is no news
    @ObservationIgnored private let audio = DispatchQueue(label: "notch.dictation", qos: .userInteractive)   // starting and stopping the microphone block, so they happen here, in order
    @ObservationIgnored private var preparingStart: Task<Void, Never>?
    @ObservationIgnored private var openingEngine: OSAllocatedUnfairLock<Bool>?  // canceled by Stop during voice processing setup
    @ObservationIgnored private let isolatedMicrophone = IsolatedMicrophone()
    @ObservationIgnored private var usingIsolation = false
    @ObservationIgnored private var isolationFailed = false
    @ObservationIgnored private var routeChangedWhileOpening = false
    @ObservationIgnored private var sharedMicrophone = true
    @ObservationIgnored private var preparingInput: Task<Void, Never>?
    @ObservationIgnored private let microphoneInUse: @Sendable () -> Bool
    @ObservationIgnored private let muteOutput: @MainActor @Sendable (Bool) -> Bool
    typealias CloseMicrophone = @Sendable () -> Void
    // Open and close run in order on the audio queue. Only a successful open owns a tap.
    @ObservationIgnored private nonisolated let activeInput = OSAllocatedUnfairLock<CloseMicrophone?>(initialState: nil)
    @ObservationIgnored private let usesSystemInput: Bool
    @ObservationIgnored private let openMicrophone: @Sendable (AVAudioEngine, MicrophoneSession, Loudness, Int) throws -> CloseMicrophone
    @ObservationIgnored private let microphonePermission: @MainActor @Sendable () -> AVAuthorizationStatus
    @ObservationIgnored private let requestMicrophone: @MainActor @Sendable () async -> Bool
    @ObservationIgnored private var settled = ""                      // what the recogniser will not change any more
    @ObservationIgnored private var guess = ""                        // its current reading of the last second or so
    @ObservationIgnored private var settledWords: [Word] = []
    @ObservationIgnored private var fade: Task<Void, Never>?          // the two-second clock of the COPIED band

    nonisolated init(microphonePermission: @escaping @MainActor @Sendable () -> AVAuthorizationStatus = { AVCaptureDevice.authorizationStatus(for: .audio) },
                     requestMicrophone: @escaping @MainActor @Sendable () async -> Bool = { await AVCaptureDevice.requestAccess(for: .audio) },
                     microphoneInUse: @escaping @Sendable () -> Bool = { RecordingMicrophone.usedByAnotherProcess() },
                     muteOutput: @escaping @MainActor @Sendable (Bool) -> Bool = {
                         if $0 { return Quiet.begin() }
                         Quiet.end()
                         return false
                     },
                     openMicrophone: (@Sendable (AVAudioEngine, MicrophoneSession, Loudness, Int) throws -> CloseMicrophone)? = nil) {
        self.microphoneInUse = microphoneInUse
        self.muteOutput = muteOutput
        self.usesSystemInput = openMicrophone == nil
        self.openMicrophone = openMicrophone ?? { try Dictation.open($0, into: $1, loudness: $2, patience: $3) }
        self.microphonePermission = microphonePermission
        self.requestMicrophone = requestMicrophone
    }

    /// INCOGNITO in Settings: dictating works as always but makes no sound (and the notch shows nothing; see `Console`).
    private var incognito: Bool { UserDefaults.standard.bool(forKey: Prefs.incognito) }

    /// Discover input devices and prepare the selected speech model off the first keypress.
    func prepare() {
        let warmInput = !Prefs.isSwitchedOff("DICT")
        Task.detached(priority: .utility) {
            LocalDictation.recover()
            if warmInput { _ = RecordingMicrophone.usedByAnotherProcess() }
        }
        prepareIsolation()
        prepareNextAppleSession()
    }

    private func prepareIsolation() {
        let prefs = UserDefaults.standard
        guard usesSystemInput, !shuttingDown, !Prefs.isSwitchedOff("DICT"),
              microphonePermission() == .authorized else { return }
        let clean = prefs.bool(forKey: Prefs.clean)
        audio.async { [isolatedMicrophone] in isolatedMicrophone.prepare(clean: clean) }
    }

    func prepareNextAppleSession() {
        guard !shuttingDown, selected == .apple, !Prefs.isSwitchedOff("DICT") else {
            preparedApple = nil
            return
        }
        guard started == nil, finishingSession == nil, preparedApple == nil else { return }
        if let ready {
            preparedApple = Recognizer.Prepared(ready)
        } else if Hardware.canDictate { discoverAppleModel() }
    }

    private func discoverAppleModel() {
        guard discovery == nil, !shuttingDown else { return }
        discovery = Task(priority: .userInitiated) {
            let available = await Recognizer.setup(fetch: true)
            discovery = nil
            ready = available
            let waiting = discoveryWaiters.values
            discoveryWaiters.removeAll()
            for waiter in waiting { waiter.resume(returning: available) }
            if available != nil { prepareNextAppleSession() }
        }
    }

    private func findAppleModel() async -> Recognizer.Configuration? {
        if let ready { return ready }
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { reply in
                guard !Task.isCancelled, !shuttingDown else { reply.resume(returning: nil); return }
                discoveryWaiters[id] = reply
                discoverAppleModel()
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.discoveryWaiters.removeValue(forKey: id)?.resume(returning: nil) }
        }
    }

    /// The key in the panel, a press on the strip, or the global shortcut.
    func toggle() {
        if started != nil { stop() }
        else if finishingModel != nil { cancelFinishing() }
        else if preparingStart != nil {
            cancelStart()
            if !incognito { say("DICTATION CANCELED") }
        } else if finishingSession != nil {
            restartRequested.toggle()
            if !incognito { say(restartRequested ? "STARTING AFTER DICTATION" : "DICTATION CANCELED") }
        } else { start() }
    }

    /// A hidden shortcut can no longer stop the microphone, especially when Incognito hides the strip.
    func switchedOff() {
        audio.async { [isolatedMicrophone] in isolatedMicrophone.discardStandby() }
        preparedApple = nil
        restartRequested = false
        cancelStart()
        if started != nil { stop(allowPaste: false) }
    }

    private func cancelStart() {
        preparingStart?.cancel()
        preparingStart = nil
    }

    private func start() {
        guard !shuttingDown else { return }
        guard !Prefs.isSwitchedOff("DICT") else { return }   // switched off in Settings: its shortcut does nothing either
        let selection = selected
        if selection == .apple, ready == nil, !Hardware.canDictate { return say("THIS MAC CANNOT USE APPLE SPEECH") }
        if case .local(let model) = selection, let issue = model.provider.dictationSetupIssue { return say(issue) }
        switch microphonePermission() {
        case .authorized: break
        case .notDetermined:   // the very first time: macOS asks, and a yes starts the dictation
            preparingStart = Task {
                guard !Task.isCancelled else { return }
                let allowed = await requestMicrophone()
                guard !Task.isCancelled else { return }
                preparingStart = nil
                if allowed { start() } else { say("NEEDS MICROPHONE") }
            }
            return
        default: return say("NEEDS MICROPHONE")
        }
        let generation = UUID()
        sessionID = generation
        let recognizer = MicrophoneSession(update: { [weak self] text, final in
            guard let self, self.sessionID == generation else { return }
            self.take(text, final: final)
        }, failed: { [weak self] error in
            guard let self, self.sessionID == generation, self.started != nil else { return }
            self.stop(interrupted: Self.failureMessage(error))
        }, retiredFailed: { [weak self] _ in
            guard let self, self.sessionID == generation else { return }
            self.say("PREVIOUS MODEL COULD NOT FINISH")
        })
        guard activate(selection, in: recognizer) else { return }
        self.recognizer = recognizer
        settled = ""; guess = ""; settledWords = []; words = []
        fade?.cancel(); copied = nil; done = false; pasted = false
        started = Date()
        isolationFailed = false
        recovery = MicrophoneRecovery()
        prepareInput(into: recognizer, initial: true)
    }

    /// Device discovery can stall on a newly connected headset. Leave the strip and its Stop action
    /// responsive, then settle playback before voice processing can reconfigure the output route.
    private func prepareInput(into recognizer: MicrophoneSession, initial: Bool) {
        inputRequestedAt = CACurrentMediaTime()
        let generation = sessionID
        preparingInput = Task {
            let shared = await Task.detached(priority: .userInitiated, operation: microphoneInUse).value
            guard !Task.isCancelled, sessionID == generation, self.recognizer === recognizer else { return }
            preparingInput = nil
            _ = applyMuting(sharedInput: shared)
            let clean = !shared && (NSApp.delegate as? AppDelegate)?.tools.isRecording != true && UserDefaults.standard.bool(forKey: Prefs.clean)
            let engine = fresh()
            let canceled = OSAllocatedUnfairLock(initialState: false)
            openingEngine = canceled
            let isolate = usesSystemInput && !shared && (NSApp.delegate as? AppDelegate)?.tools.isRecording != true && !isolationFailed
            audio.async { [isolatedMicrophone, loudness, openMicrophone] in
                guard !canceled.withLock({ $0 }) else { return }
                if isolate {
                    do {
                        let close = try isolatedMicrophone.open(clean: clean, shouldStart: { !canceled.withLock { $0 } }, receive: { sound in
                            Self.receive(sound, into: recognizer, loudness: loudness)
                        }, routeChanged: {
                            Task { @MainActor in
                                guard self.engine === engine else { return }
                                if self.openingEngine != nil { self.routeChangedWhileOpening = true }
                                else { self.changed(engine, silent: true) }
                            }
                        }, failed: { error in
                            Log.failed(.dictation, "the microphone voice-isolation filter stopped", error: error)
                            Task { @MainActor in
                                guard self.engine === engine else { return }
                                self.isolationFailed = true
                                self.changed(engine, silent: true)
                            }
                        })
                        self.activeInput.withLock { $0 = close }
                        Task { @MainActor in self.inputOpened(engine, generation: generation, initial: initial, isolated: true) }
                        return
                    } catch is CancellationError { return } catch {
                        Log.failed(.dictation, "the input-only microphone could not start, using duplex voice processing", error: error)
                    }
                }
                guard !canceled.withLock({ $0 }) else { return }
                if clean, Dictation.clean(engine) {
                    Task { @MainActor in if self.engine === engine { self.cleaned = CACurrentMediaTime() } }
                }
                guard !canceled.withLock({ $0 }) else { return }
                do {
                    let close = try openMicrophone(engine, recognizer, loudness, initial ? 0 : 20)
                    self.activeInput.withLock { $0 = close }
                    Task { @MainActor in self.inputOpened(engine, generation: generation, initial: initial, isolated: false) }
                } catch {
                    Log.failed(.dictation, "the microphone would not start", error: error)
                    Task { @MainActor in self.fail(engine, in: recognizer) }
                }
            }
        }
    }

    private func inputOpened(_ engine: AVAudioEngine, generation: UUID, initial: Bool, isolated: Bool) {
        guard sessionID == generation, started != nil, self.engine === engine else { return }
        openingEngine = nil
        usingIsolation = isolated
        recovery.opened(at: CACurrentMediaTime())
        watch(engine)
        // A headset can change the default output as the microphone opens. Keep the old output
        // quiet while applying the same decision to the new route.
        let muted = applyMuting(sharedInput: sharedMicrophone)
        if isolated, isolationFailed || routeChangedWhileOpening { return changed(engine, silent: true) }
        if initial, !muted, !incognito { Sound.listen.play() }
        if UserDefaults.standard.bool(forKey: Prefs.hear) { startMacSound() }
    }

    @discardableResult private func applyMuting(sharedInput: Bool) -> Bool {
        sharedMicrophone = sharedInput
        let muted = started != nil && UserDefaults.standard.bool(forKey: Prefs.hush)
            && !UserDefaults.standard.bool(forKey: Prefs.hear)
            && (NSApp.delegate as? AppDelegate)?.tools.isRecording != true && !sharedInput
        return muteOutput(muted)
    }

    /// A preference change or a finished recording can change playback while dictation is active.
    func updateMuting() {
        guard started != nil else { return }
        if preparingInput != nil { applyMuting(sharedInput: true) }
        else {
            _ = applyMuting(sharedInput: microphoneInUse())
        }
    }

    /// Settings can change while the microphone is still starting or while it is already sending buffers.
    func setHearing(_ enabled: Bool) {
        guard enabled else { MacSound.stop(); updateMuting(); return }
        _ = muteOutput(false)
        MacSound.ask()
        if started != nil, usingIsolation || engine?.isRunning == true { startMacSound() }
    }

    private func startMacSound() {
        let generation = sessionID
        MacSound.start { line in
            Task { @MainActor in
                guard self.sessionID == generation, self.started != nil, UserDefaults.standard.bool(forKey: Prefs.hear) else { return }
                self.say(line)
            }
        }
    }

    /// Selecting a model on the listening strip routes subsequent buffers to it. The old decoder
    /// keeps the audio up to the cut, and the preference changes only once the new decoder is ready.
    func switchModel(to model: DictationModel) {
        guard started != nil, let recognizer else { return }
        preparingSwitch?.cancel()
        guard model != activeModel else { return }
        if model == .apple, !Hardware.canDictate { return say("THIS MAC CANNOT USE APPLE SPEECH") }
        if case .local(let local) = model, let issue = local.provider.dictationSetupIssue { return say(issue) }
        if model == .apple, ready == nil {
            say("GETTING SPEECH MODEL")
            preparingSwitch = Task {
                let setup = await findAppleModel()
                guard !Task.isCancelled, self.recognizer === recognizer else { return }
                guard let setup else { return say("NO SPEECH MODEL") }
                ready = setup
                switchModel(to: model)
            }
            return
        }
        if activate(model, in: recognizer) { UserDefaults.standard.set(model.saved, forKey: Prefs.dictationModel) }
    }

    private func activate(_ model: DictationModel, in session: MicrophoneSession) -> Bool {
        do {
            try session.use { update, failed in
                switch model {
                case .apple:
                    guard let ready else {
                        return PreparingAppleSpeech(prepare: { [weak self] in
                            guard let self, let available = await self.findAppleModel() else { throw Scribe.Failure.said("No Apple speech model available") }
                            try Task.checkCancellation()
                            return Recognizer.Prepared(available)
                        }, update: update, failed: failed)
                    }
                    let prepared = preparedApple ?? Recognizer.Prepared(ready)
                    preparedApple = nil
                    return Recognizer(prepared: prepared, update: update, failed: failed)
                case .local(let local):
                    return try LocalDictation(provider: local.provider, update: update, failed: failed)
                }
            }
        } catch {
            say("COULD NOT PREPARE DICTATION")
            return false
        }
        activeModel = model
        modelName = model.label(scribeName: nil)
        if model == .local(.scribe) {
            let generation = sessionID
            Task {
                let name = await Scribe.ModelInfo.shared.name()
                guard sessionID == generation, activeModel == model else { return }
                modelName = model.label(scribeName: name)
                if finishingModel != nil { finishingModel = modelName }
            }
        }
        return true
    }

    /// A new engine, for the microphone the Mac uses now, and a watch on it: see `changed`.
    private func fresh() -> AVAudioEngine {
        let engine = AVAudioEngine()
        watching = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self, weak engine] _ in
            MainActor.assumeIsolated { if let self, let engine { self.changed(engine) } }
        }
        self.engine = engine
        return engine
    }

    private func relinquishEngine() {
        usingIsolation = false
        routeChangedWhileOpening = false
        openingEngine?.withLock { $0 = true }
        openingEngine = nil
        preparingInput?.cancel()
        preparingInput = nil
        if let watching { NotificationCenter.default.removeObserver(watching) }
        watching = nil
        engine = nil
    }

    private nonisolated func closeInput() {
        let close = activeInput.withLock { input in
            defer { input = nil }
            return input
        }
        close?()
    }

    /// macOS stopped `old` because its microphone changed: another one took over, or the same one now delivers its
    /// sound differently. AirPods do the second every time: they switch to their call mode a moment after their
    /// microphone opens. A stopped engine hears nothing more, so a dictation that is running goes on with a new one;
    /// the recogniser is the same, and what was said so far is kept. Also used for a microphone that sends nothing: see `watch`.
    private func changed(_ old: AVAudioEngine, silent: Bool = false) {
        // Voice processing can announce its configuration change before start() returns.
        // An open failure or the first-buffer watchdog handles a real change during setup.
        guard engine === old, openingEngine == nil else { return }
        // Switching the cleaning on or off makes macOS say this once, a moment later, about a microphone that is as it was.
        if !silent, CACurrentMediaTime() - cleaned < 2, old.isRunning { return }
        guard started != nil, let recognizer else { return }
        relinquishEngine()
        audio.async { self.closeInput() }
        // A microphone that keeps changing would start this over and over: after five times the dictation ends.
        guard recovery.retry() else {
            Log.failed(.dictation, "the microphone kept changing")
            return stop(interrupted: "MICROPHONE DISCONNECTED")
        }
        prepareInput(into: recognizer, initial: false)
    }

    /// A microphone can start without complaint and send nothing. An engine made while AirPods are still connecting
    /// does this: macOS hands it a device that is gone a moment later, and as the AirPods keep their number it would be
    /// kept and every later dictation would hear nothing too. So if no sound has come a second and a half after the
    /// start, `engine` is put aside and the dictation goes on with a new one, as when the microphone changes.
    private func watch(_ engine: AVAudioEngine) {
        let since = CACurrentMediaTime()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self, weak engine] in
            MainActor.assumeIsolated {
                guard let self, let engine, self.engine === engine, self.started != nil else { return }
                if self.loudness.heard(since: since) {
                    self.recovery.heard(at: CACurrentMediaTime())
                    self.watch(engine)
                } else {
                    Log.failed(.dictation, "the microphone sent no sound, so it was started again")
                    self.changed(engine, silent: true)
                }
            }
        }
    }

    /// Enables macOS's voice processing for `engine`'s microphone: with it, background noise and the echo of
    /// what the Mac plays are taken out before the sound arrives, and the microphone modes in the menu bar (Voice
    /// Isolation) apply to Notch. True if that changed anything. Takes about a second, so it runs on `audio`, and
    /// before the engine starts. Other sound is left as loud as it was: macOS would turn it down otherwise.
    private nonisolated static func clean(_ engine: AVAudioEngine) -> Bool {
        // Enabling processing on either I/O node configures both. Going through the output node
        // avoids constructing the ordinary microphone path immediately before replacing it.
        let output = engine.outputNode
        guard !output.isVoiceProcessingEnabled else { return false }
        do { try output.setVoiceProcessingEnabled(true) } catch {
            Log.failed(.dictation, "the microphone's sound could not be cleaned", error: error)   // the dictation goes on with the sound as it is
            return false
        }
        engine.inputNode.voiceProcessingOtherAudioDuckingConfiguration = .init(enableAdvancedDucking: false, duckingLevel: .min)
        return true
    }

    /// Starts `engine`'s microphone and sends what it hears to `recognizer`. Runs on `audio`. A microphone that is in
    /// the middle of changing reports no sound format for a moment: `patience` is how many tenths of a second to wait for one.
    private nonisolated static func open(_ engine: AVAudioEngine, into recognizer: MicrophoneSession, loudness: Loudness, patience: Int) throws -> CloseMicrophone {
        let microphone = engine.inputNode
        var format = microphone.outputFormat(forBus: 0), waited = 0
        while (format.sampleRate <= 0 || format.channelCount == 0), waited < patience {
            usleep(100_000)
            waited += 1
            format = microphone.outputFormat(forBus: 0)
        }
        microphone.removeTap(onBus: 0)
        guard format.sampleRate.isFinite, format.sampleRate > 0, format.channelCount > 0 else { throw CocoaError(.featureUnsupported) }   // 0 when there is no microphone to listen on
        let size = AVAudioFrameCount(format.sampleRate / 10)   // a tenth of a second at a time, the shortest the system offers
        let listen: AVAudioNodeTapBlock = { sound, _ in receive(SpeechBuffers.firstChannel(of: sound), into: recognizer, loudness: loudness) }
        if #available(macOS 27, *) {
            // macOS 27 retired the plain `installTap` for this one, which reports a problem instead of crashing on one.
            // (Swift has no tidier spelling for it yet: the underscores and the empty `error` are how it arrives.)
            try microphone.__installTap(onBus: 0, bufferSize: size, format: format, error: (), block: listen)
        } else {
            // macOS 26 has only the plain one, which stops the app on a format it cannot take: the check above
            // rules out the usual cause, no microphone.
            microphone.installTap(onBus: 0, bufferSize: size, format: format, block: listen)
        }
        let close: CloseMicrophone = {
            microphone.removeTap(onBus: 0)
            engine.stop()
        }
        engine.prepare()
        do { try engine.start() } catch {
            close()
            throw error
        }
        return close
    }

    private nonisolated static func receive(_ sound: AVAudioPCMBuffer, into recognizer: MicrophoneSession, loudness: Loudness) {
        MacSound.mix(into: sound)
        loudness.take(sound)
        recognizer.hear(sound)
    }

    /// The microphone would not start.
    private func fail(_ engine: AVAudioEngine, in recognizer: MicrophoneSession) {
        guard self.engine === engine, self.recognizer === recognizer else { return }
        stop(interrupted: "NO MICROPHONE")
    }

    private static func failureMessage(_ error: Error) -> String {
        if case Scribe.Failure.said(let why) = error { return Transcript.line(for: why) }
        return "DICTATION COULD NOT FINISH"
    }

    private func stop(interrupted: String? = nil, allowPaste: Bool = true) {
        guard let recognizer else {
            started = nil
            _ = muteOutput(false)
            return
        }
        let generation = sessionID
        preparingSwitch?.cancel()
        let delayed = usesLocalModel || recognizer.changedModel
        let target = interrupted == nil && allowPaste && UserDefaults.standard.bool(forKey: Prefs.paste)
            ? (NSApp.delegate as? AppDelegate)?.dictationRecipient.flatMap { DictationPasteTarget.capture(in: $0) } : nil
        relinquishEngine()
        finishingSession = recognizer
        finishingModel = delayed ? modelName : nil
        self.recognizer = nil
        started = nil

        copied = words.isEmpty ? nil : words.count   // the notch folds at once; COPIED lights up when it is true
        audio.async {
            self.closeInput()
            MacSound.stop()   // the Mac's sound too, if it was being heard
            Task { @MainActor in
                if self.started == nil {
                    _ = self.muteOutput(false)
                    if self.sessionID == generation, !self.incognito { Sound.heard.play() }
                }
                self.prepareIsolation()
                defer {
                    if self.sessionID == generation {
                        if self.restartRequested {
                            self.restartRequested = false
                            self.start()
                        } else { self.prepareNextAppleSession() }
                    }
                }
                do {
                    try await recognizer.finish()
                    guard self.sessionID == generation else { return }
                    if let target, NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid(),
                       let delegate = NSApp.delegate as? AppDelegate,
                       delegate.dictationRecipient?.processIdentifier == target.app.processIdentifier {
                        delegate.restoreFocus()
                        // Activation takes a run-loop turn. Never displace a different app the user switched to.
                        for _ in 0..<8 {
                            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid() else { break }
                            try await Task.sleep(for: .milliseconds(25))
                        }
                    }
                    guard self.sessionID == generation else { return }
                    self.finishingModel = nil
                    self.finishingSession = nil
                    self.finished(target: target, interrupted: interrupted)
                } catch {
                    guard self.sessionID == generation else { return }
                    self.finishingModel = nil
                    self.finishingSession = nil
                    if error is CancellationError && interrupted == nil {
                        self.copied = nil
                        return
                    }
                    self.finished(target: nil, interrupted: interrupted ?? Self.failureMessage(error))
                }
            }
        }
    }

    func cancelFinishing() {
        guard finishingModel != nil else { return }
        sessionID = UUID()
        cancel(finishingSession)
        finishingSession = nil
        finishingModel = nil
        copied = nil
    }

    private func cancel(_ session: MicrophoneSession?) {
        guard let session else { return }
        let id = UUID(), stopped = session.cancel()
        cleanups[id] = Task {
            await stopped.value
            cleanups.removeValue(forKey: id)
        }
    }

    func shutdown() {
        guard !shuttingDown else { return }
        shuttingDown = true
        discovery?.cancel()
        let waiting = discoveryWaiters.values
        discoveryWaiters.removeAll()
        for waiter in waiting { waiter.resume(returning: nil) }
        audio.async { [isolatedMicrophone] in isolatedMicrophone.discardStandby() }
        preparedApple = nil
        restartRequested = false
        cancelStart()
        preparingSwitch?.cancel()
        fade?.cancel()
        sessionID = UUID()
        started = nil
        relinquishEngine()
        audio.sync { closeInput() }
        _ = muteOutput(false)
        cancel(recognizer)
        cancel(finishingSession)
        recognizer = nil
        finishingSession = nil
    }

    func shutdownAndWait() async {
        shutdown()
        for cleanup in Array(cleanups.values) { await cleanup.value }
    }

    private func finished(target: DictationPasteTarget?, interrupted: String?) {
        let text = (settled + guess).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { copied = nil; return say(interrupted ?? "NO SPEECH") }
        // Partial results belong on the clipboard for review. Only completed dictation may type into an editor.
        let landed: Bool?
        let enabled = !Prefs.isSwitchedOff("DICT")
        do { landed = try deliver(text, to: enabled && interrupted == nil ? target : nil) }
        catch {
            copied = nil
            done = false
            return say("COULD NOT COPY DICTATION")
        }
        if interrupted != nil, !incognito { say("PARTIAL DICTATION COPIED") }
        pasted = landed
        if landed == false, !incognito { Sound.copied.play() }   // on the clipboard only: one quiet note says "paste it yourself"
        // The first time it could not go into the box for want of Accessibility, the notch says so after the band, once
        // ever. Not in INCOGNITO, which shows nothing: a later dictation says it instead.
        let tell = enabled && interrupted == nil && landed == false && !incognito && !UserDefaults.standard.bool(forKey: Prefs.toldPasteNeedsAccessibility) && pasteNeedsAccessibility
        copied = words.count
        done = true
        fade = Task {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            copied = nil
            if tell {
                UserDefaults.standard.set(true, forKey: Prefs.toldPasteNeedsAccessibility)
                say("NEEDS ACCESSIBILITY")
            }
        }
    }

    /// The recogniser has something new: a `final` piece that will not change, or its current guess at what follows.
    func take(_ text: String, final: Bool) {
        let before = settled.last { !$0.isWhitespace }
        if final {
            let piece = spellOrdinals(text, after: before, previousWord: settledWords.last?.text)
            settled += piece
            settledWords += split(piece)
            guess = ""
        } else {
            guess = spellOrdinals(text, after: before, previousWord: settledWords.last?.text)
        }
        words = settledWords + split(guess)
    }

    private func split(_ text: String) -> [Word] {
        text.split(whereSeparator: \.isWhitespace).map { Word(text: String($0), length: $0.count) }
    }
}
