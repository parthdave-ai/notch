import AVFoundation
import Foundation
import Testing
@testable import Logic

private actor PhraseProbe: RecordingTranscriber {
    nonisolated let supportsLinks = false, supportsSpeakers = false
    nonisolated var setupIssue: String? { nil }
    private(set) var sizes: [Int64] = []
    private(set) var files: [URL] = []
    let delay: Duration

    init(delay: Duration = .zero) { self.delay = delay }

    func transcribe(_ input: String, speakers: Bool, progress: @escaping @MainActor (Scribe.Line.Progress) -> Void) async throws -> Transcript {
        let url = URL(filePath: input)
        let audio = try AVAudioFile(forReading: url)
        #expect(audio.processingFormat.sampleRate == 16000)
        #expect(audio.processingFormat.channelCount == 1)
        #expect(!speakers)
        sizes.append(audio.length)
        files.append(url)
        try await Task.sleep(for: delay)
        return Transcript(title: "fixture", fullText: "phrase \(sizes.count)", turns: [])
    }
}

@MainActor private final class HeardText {
    var words = ""
    var failure: Error?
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

@Test @MainActor func localDictationStreamsAfterAPauseAndFlushesAtStop() async throws {
    let backend = PhraseProbe(), result = HeardText()
    let session = try LocalDictation(provider: backend, update: { text, _ in result.words += text }, failed: { result.failure = $0 })
    for _ in 0..<74 { session.hear(audioPiece(level: 0.1)) }
    for _ in 0..<7 { session.hear(audioPiece(level: 0)) }
    let until = ContinuousClock.now + .seconds(20)
    while result.words.isEmpty, ContinuousClock.now < until { try await Task.sleep(for: .milliseconds(10)) }
    #expect(result.words == "phrase 1")
    session.hear(audioPiece(rate: 48000, level: 0.2))
    try await session.finish()
    #expect(result.words == "phrase 1 phrase 2")
    #expect(result.failure == nil)
    let sizes = await backend.sizes
    #expect(sizes.count == 2)
    #expect(abs(sizes.reduce(0, +) - 82 * 1600) <= 1610)   // leading/trailing digital silence between two phrases may be skipped
    for file in await backend.files { #expect(!FileManager.default.fileExists(atPath: file.deletingLastPathComponent().path)) }
}

@Test @MainActor func cancellingPendingDictationNeverDeliversText() async throws {
    let backend = PhraseProbe(delay: .seconds(30)), result = HeardText()
    let session = try LocalDictation(provider: backend, update: { text, _ in result.words += text }, failed: { result.failure = $0 })
    session.hear(audioPiece(level: 0.2))
    let finishing = Task { try await session.finish() }
    let until = ContinuousClock.now + .seconds(20)
    while await backend.files.isEmpty, ContinuousClock.now < until { try await Task.sleep(for: .milliseconds(10)) }
    #expect(await backend.files.count == 1)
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

@Test @MainActor func aShortLocalPhraseAppearsWhileTheMicrophoneStaysOpen() async throws {
    let backend = PhraseProbe(), result = HeardText()
    let session = try LocalDictation(provider: backend, update: { text, _ in result.words += text }, failed: { result.failure = $0 })
    for _ in 0..<4 { session.hear(audioPiece(level: 0.1)) }
    for _ in 0..<13 { session.hear(audioPiece(level: 0)) }
    let until = ContinuousClock.now + .seconds(4)
    while result.words.isEmpty, ContinuousClock.now < until { try await Task.sleep(for: .milliseconds(10)) }
    #expect(result.words == "phrase 1")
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

    init(_ update: @escaping MicrophoneSession.Update) {
        self.update = update
        (end, unlock) = AsyncStream<Void>.makeStream()
    }

    var frames: Int { lock.withLock { heard } }
    func hear(_ buffer: AVAudioPCMBuffer) { lock.withLock { heard += Int(buffer.frameLength) } }
    func finish() async throws { for await _ in end {}; try Task.checkCancellation() }
    func release() { unlock.finish() }
    func cancel() { release() }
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
