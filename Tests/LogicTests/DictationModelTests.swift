import AVFoundation
import Foundation
import Testing
@testable import Logic

private actor PhraseProbe: RecordingTranscriber {
    nonisolated let supportsLinks = false, supportsSpeakers = false
    nonisolated var setupIssue: String? { nil }
    private(set) var sizes: [Int64] = []
    private(set) var files: [URL] = []
    nonisolated let started = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
    let waitForCancellation: Bool

    init(waitForCancellation: Bool = false) { self.waitForCancellation = waitForCancellation }

    func transcribe(_ input: String, speakers: Bool, progress: @escaping @MainActor (Scribe.Line.Progress) -> Void) async throws -> Transcript {
        let url = URL(filePath: input)
        let audio = try AVAudioFile(forReading: url)
        #expect(audio.processingFormat.sampleRate == 16000)
        #expect(audio.processingFormat.channelCount == 1)
        #expect(!speakers)
        sizes.append(audio.length)
        files.append(url)
        started.continuation.yield(())
        if waitForCancellation {
            let gate = AsyncStream<Void>.makeStream()
            defer { gate.continuation.finish() }
            for await _ in gate.stream {}
            try Task.checkCancellation()
        }
        return Transcript(title: "fixture", fullText: "phrase \(sizes.count)", turns: [])
    }
}

@MainActor private final class HeardText {
    var words = ""
    var failure: Error?
    let updates = AsyncStream<String>.makeStream(bufferingPolicy: .bufferingNewest(1))

    func receive(_ text: String) {
        words += text
        updates.continuation.yield(words)
    }

    func failed(_ error: Error) {
        failure = error
        updates.continuation.finish()
    }
}

private func audioPiece(rate: Double = 16000, level: Float) -> AVAudioPCMBuffer {
    let count = AVAudioFrameCount(rate / 10)
    let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count)!
    buffer.frameLength = count
    buffer.floatChannelData![0].update(repeating: level, count: Int(count))
    return buffer
}

@Test func dictationPreferencesStaySeparateFromRecordings() {
    #expect(DictationModel(saved: nil) == .apple)
    #expect(DictationModel(saved: "scribe") == .local(.scribe))
    #expect(DictationModel(saved: "invalid") == .apple)
    let file = RecordingModel(engine: .whisper, file: URL(filePath: "/models/ggml-large-v3.bin"))
    #expect(DictationModel(saved: DictationModel.local(file).saved) == .local(file))
    #expect(DictationModel.local(file).label(scribeName: nil) == "Whisper large-v3")
    #expect(Prefs.dictationModel != Prefs.transcriptionModel)
}

@Test func repeatedBrokenInputsStopWhileAStableMicrophoneResetsTheRetryBudget() {
    var recovery = MicrophoneRecovery()
    for opening in 0..<5 {
        recovery.opened(at: Double(opening))
        recovery.heard(at: Double(opening) + 1.5)
        let retried = recovery.retry()
        #expect(retried)
    }
    let exhausted = recovery.retry()
    #expect(!exhausted)

    var healthy = MicrophoneRecovery()
    for start in stride(from: 0.0, to: 100, by: 12) {
        let retried = healthy.retry()
        #expect(retried)
        healthy.opened(at: start)
        healthy.heard(at: start + 10)
    }
}

@Test func muteRecoveryRetainsDisconnectedOutputsUntilTheyCanBeRestored() {
    withTwoSettings { settings, _ in
        settings.set("Headset", forKey: Prefs.mutedOutput)
        Quiet.recover(in: settings) { _ in false }
        #expect(settings.string(forKey: Prefs.mutedOutput) == "Headset")
        settings.set(["Headset", "Speakers"], forKey: Prefs.mutedOutput)
        var tried: [String] = []
        Quiet.recover(in: settings) { tried.append($0); return $0 == "Speakers" }
        #expect(tried == ["Headset", "Speakers"])
        #expect(settings.string(forKey: Prefs.mutedOutput) == "Headset")
        Quiet.recover(in: settings) { $0 == "Headset" }
        #expect(settings.object(forKey: Prefs.mutedOutput) == nil)
    }
}

@Test(.timeLimit(.minutes(1))) @MainActor func localDictationStreamsAfterAPauseAndFlushesAtStop() async throws {
    let backend = PhraseProbe(), result = HeardText()
    let session = try LocalDictation(provider: backend, update: { text, _ in result.receive(text) }, failed: { result.failed($0) })
    defer { session.cancel() }
    for _ in 0..<74 { session.hear(audioPiece(level: 0.1)) }
    for _ in 0..<7 { session.hear(audioPiece(level: 0)) }
    var updates = result.updates.stream.makeAsyncIterator()
    #expect(await updates.next() == "phrase 1")
    session.hear(audioPiece(rate: 48000, level: 0.2))
    try await session.finish()
    #expect(result.words == "phrase 1 phrase 2")
    #expect(result.failure == nil)
    let sizes = await backend.sizes
    #expect(sizes.count == 2)
    #expect(abs(sizes.reduce(0, +) - 82 * 1600) <= 1610)   // leading/trailing digital silence between two phrases may be skipped
    for file in await backend.files { #expect(!FileManager.default.fileExists(atPath: file.deletingLastPathComponent().path)) }
}

@Test(.timeLimit(.minutes(1))) @MainActor func cancellingPendingDictationNeverDeliversText() async throws {
    let backend = PhraseProbe(waitForCancellation: true), result = HeardText()
    let session = try LocalDictation(provider: backend, update: { text, _ in result.receive(text) }, failed: { result.failed($0) })
    defer { session.cancel() }
    session.hear(audioPiece(level: 0.2))
    let finishing = Task {
        defer { backend.started.continuation.finish() }
        try await session.finish()
    }
    var started = backend.started.stream.makeAsyncIterator()
    try #require(await started.next() != nil)
    session.cancel()
    await #expect(throws: CancellationError.self) { try await finishing.value }
    #expect(result.words.isEmpty && result.failure == nil)
    for file in await backend.files { #expect(!FileManager.default.fileExists(atPath: file.path)) }
}

@Test func silenceDoesNotLaunchDictationInference() async throws {
    let backend = PhraseProbe()
    let session = try LocalDictation(provider: backend, update: { _, _ in Issue.record("Unexpected text") }, failed: { _ in Issue.record("Unexpected failure") })
    session.hear(audioPiece(level: 0))
    try await session.finish()
    #expect(await backend.files.isEmpty)
}

@Test(.timeLimit(.minutes(1))) @MainActor func cancellingLiveDictationWaitsForItsDecoderAndPrivateAudio() async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let weights = folder.appending(path: "weights.bin"), tool = folder.appending(path: "whisper-cli")
    try Data().write(to: weights)
    try #"""
    #!/bin/sh
    trap '' TERM
    printf '%s\n' "$4" "$$" > "$2.tmp"
    mv "$2.tmp" "$2.ready"
    exec /bin/sleep 20
    """#.write(to: tool, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: tool.path)
    let provider = FileTranscriber(model: .init(engine: .whisper, file: weights), toolDirectories: [folder])
    let session = MicrophoneSession(update: { _, _ in Issue.record("Cancelled speech was delivered") },
                                    failed: { _ in Issue.record("User cancellation reported as a failure") }, retiredFailed: { _ in })
    try session.use { update, failed in try LocalDictation(provider: provider, update: update, failed: failed) }
    defer { session.cancel() }
    session.hear(audioPiece(level: 0.2))
    for _ in 0..<14 { session.hear(audioPiece(level: 0)) }
    let ready = weights.appendingPathExtension("ready")
    let deadline = ContinuousClock.now + .seconds(5)
    while !FileManager.default.fileExists(atPath: ready.path), ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(10))
    }
    let lines = try String(contentsOf: ready, encoding: .utf8).split(whereSeparator: \.isNewline)
    try #require(lines.count == 2)
    let audio = URL(filePath: String(lines[0])), pid = try #require(Int32(lines[1]))
    #expect(FileManager.default.fileExists(atPath: audio.path))
    await session.cancel().value
    #expect(kill(pid, 0) == -1 && errno == ESRCH)
    #expect(!FileManager.default.fileExists(atPath: audio.deletingLastPathComponent().path))
}

@Test func microphoneReadsTheFirstChannelOfEveryFrame() {
    for interleaved in [true, false] {
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48000, channels: 2, interleaved: interleaved)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4)!
        buffer.frameLength = 4
        let channels = buffer.floatChannelData!
        for frame in 0..<4 {
            channels[0][frame * buffer.stride] = Float(frame + 1) / 10
            if interleaved { channels[0][frame * buffer.stride + 1] = -0.5 }
            else { channels[1][frame] = -0.5 }
        }
        let mono = SpeechBuffers.firstChannel(of: buffer)
        #expect(mono.format.channelCount == 1 && mono.frameLength == 4)
        #expect(Array(UnsafeBufferPointer(start: mono.floatChannelData![0], count: 4)) == [0.1, 0.2, 0.3, 0.4])
        #expect(SpeechBuffers.firstChannel(of: mono) === mono)
    }
}

@Test(.timeLimit(.minutes(1))) @MainActor func aShortLocalPhraseAppearsWhileTheMicrophoneStaysOpen() async throws {
    let backend = PhraseProbe(), result = HeardText()
    let session = try LocalDictation(provider: backend, update: { text, _ in result.receive(text) }, failed: { result.failed($0) })
    defer { session.cancel() }
    for _ in 0..<4 { session.hear(audioPiece(level: 0.1)) }
    for _ in 0..<13 { session.hear(audioPiece(level: 0)) }
    var updates = result.updates.stream.makeAsyncIterator()
    #expect(await updates.next() == "phrase 1")
    try await session.finish()
    #expect(await backend.sizes.count == 1)
}

@Test func whisperDictationUsesPreparedAudioWithoutFFmpeg() async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "notch-pcm-test-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let wav = folder.appending(path: "voice.wav"), weights = folder.appending(path: "weights.bin")
    try Data().write(to: wav)
    try Data().write(to: weights)
    let cli = folder.appending(path: "whisper-cli")
    try """
    #!/bin/sh
    set -eu
    test "$(basename "$4")" = voice.wav
    printf 'direct microphone audio' > "$7.txt"
    """.write(to: cli, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: cli.path)
    let provider: any RecordingTranscriber = FileTranscriber(model: .init(engine: .whisper, file: weights), toolDirectories: [folder])
    #expect(provider.setupIssue == "INSTALL FFMPEG")
    #expect(provider.dictationSetupIssue == nil)
    let result = try await provider.transcribeMicrophonePCM(wav)
    #expect(result.fullText == "direct microphone audio")
    #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() == ["voice.wav", "weights.bin", "whisper-cli"])
}

private final class SwitchProbe: MicrophoneRecognizer, @unchecked Sendable {
    private let lock = NSLock()
    private var heard = 0
    let update: MicrophoneSession.Update
    private let end: AsyncStream<Void>
    private let unlock: AsyncStream<Void>.Continuation
    private let failure: Error?

    init(_ update: @escaping MicrophoneSession.Update, failure: Error? = nil) {
        self.update = update
        self.failure = failure
        (end, unlock) = AsyncStream<Void>.makeStream()
    }

    var frames: Int { lock.withLock { heard } }
    func hear(_ buffer: AVAudioPCMBuffer) { lock.withLock { heard += Int(buffer.frameLength) } }
    func finish() async throws {
        for await _ in end {}
        try Task.checkCancellation()
        if let failure { throw failure }
    }
    func release() { unlock.finish() }
    func cancel() -> Task<Void, Never> { release(); return Task {} }
}

@Test @MainActor func liveSwitchKeepsAudioAndTextInCaptureOrder() async throws {
    var stable = "", preview = ""
    let session = MicrophoneSession(update: { text, final in
        if final { stable += text; preview = "" } else { preview = text }
    }, failed: { _ in Issue.record("Active model failed") }, retiredFailed: { _ in Issue.record("Retired model failed") })
    var first: SwitchProbe!, second: SwitchProbe!, third: SwitchProbe!
    try session.use { update, _ in first = SwitchProbe(update); return first }
    session.hear(audioPiece(level: 0.1))
    first.update("Apple preview", false)
    #expect(preview == "Apple preview")
    try session.use { update, _ in second = SwitchProbe(update); return second }
    session.hear(audioPiece(rate: 48000, level: 0.2))
    second.update("Parakeet phrase", true)
    try session.use { update, _ in third = SwitchProbe(update); return third }
    third.update("Whisper preview", false)
    third.update("Whisper final", true)
    session.hear(audioPiece(rate: 32000, level: 0.3))
    #expect(first.frames == 1600 && second.frames == 4800 && third.frames == 3200)
    #expect(session.changedModel && stable.isEmpty && preview == "Apple preview")
    second.release()
    third.release()
    let stop = Task { try await session.finish() }
    first.update("Apple final.", true)
    first.release()
    try await stop.value
    #expect(stable == "Apple final. Parakeet phrase Whisper final")
    #expect(preview.isEmpty)
}

@Test @MainActor func failedSwitchKeepsListeningAndAProvisionalEndingSurvives() async throws {
    var stable = ""
    let session = MicrophoneSession(update: { if $1 { stable += $0 } }, failed: { _ in }, retiredFailed: { _ in })
    var first: SwitchProbe!, second: SwitchProbe!
    try session.use { update, _ in first = SwitchProbe(update); return first }
    #expect(throws: CocoaError.self) { try session.use { _, _ in throw CocoaError(.featureUnsupported) } }
    session.hear(audioPiece(level: 0.1))
    #expect(first.frames == 1600 && !session.changedModel)
    first.update("last preview", false)
    try session.use { update, _ in second = SwitchProbe(update); return second }
    second.update("next phrase", true)
    second.release()
    first.release()
    try await session.finish()
    #expect(stable == "last preview next phrase")
}

@Test @MainActor func cancellingDuringLiveSwitchSuppressesLateResults() async throws {
    var received = ""
    let session = MicrophoneSession(update: { text, _ in received += text }, failed: { _ in }, retiredFailed: { _ in })
    var first: SwitchProbe!, second: SwitchProbe!
    try session.use { update, _ in first = SwitchProbe(update); return first }
    try session.use { update, _ in second = SwitchProbe(update); return second }
    second.update("queued", true)
    session.cancel()
    first.update("late", true)
    session.hear(audioPiece(level: 0.1))
    await #expect(throws: CancellationError.self) { try await session.finish() }
    #expect(received.isEmpty && second.frames == 0)
}


@Test @MainActor func retiredDecoderFailurePreservesLaterWordsAndMarksTranscriptIncomplete() async throws {
    var text = "", retired = 0
    let session = MicrophoneSession(update: { words, final in if final { text += words } },
                                    failed: { _ in Issue.record("The active decoder was healthy") },
                                    retiredFailed: { _ in retired += 1 })
    var first: SwitchProbe!, second: SwitchProbe!
    try session.use { update, _ in first = SwitchProbe(update, failure: CocoaError(.fileReadCorruptFile)); return first }
    first.update("Already heard", true)
    try session.use { update, _ in second = SwitchProbe(update); return second }
    second.update("from the next model", true)
    first.release()
    second.release()
    await #expect(throws: CocoaError.self) { try await session.finish() }
    #expect(text == "Already heard from the next model" && retired == 1)
}
