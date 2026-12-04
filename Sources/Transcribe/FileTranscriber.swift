import Foundation
import Darwin
import AVFoundation

/// Local models with whisper.cpp's text-file interface. Each job owns its PCM and output files.
struct FileTranscriber: RecordingTranscriber {
    let model: RecordingModel
    var toolDirectories = [Bundle.main.bundleURL.appending(path: "Contents/Helpers/Speech"), URL(filePath: "/opt/homebrew/bin"), URL(filePath: "/usr/local/bin")]
    let supportsLinks = false, supportsSpeakers = false
    private var command: String { model.engine == .parakeet ? "parakeet-cli" : "whisper-cli" }

    private func executable(_ name: String) -> URL? {
        toolDirectories.map { $0.appending(path: name) }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    var setupIssue: String? {
        dictationSetupIssue
    }

    var dictationSetupIssue: String? {
        guard executable(command) != nil else { return "INSTALL " + command.uppercased() }
        guard let file = model.file, FileManager.default.isReadableFile(atPath: file.path),
              (try? file.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { return "SELECT A READABLE MODEL FILE" }
        return nil
    }

    func transcribe(_ input: String, speakers: Bool, progress: @escaping @MainActor (Scribe.Line.Progress) -> Void) async throws -> Transcript {
        guard input.hasPrefix("/") else { throw Scribe.Failure.said("Links need the Scribe model") }
        if let issue = setupIssue { throw Scribe.Failure.said(issue) }
        let directory = FileManager.default.temporaryDirectory.appending(path: "notch-asr-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: directory) }
        let wav = directory.appending(path: "audio.wav")
        let source = URL(filePath: input), title = source.deletingPathExtension().lastPathComponent
        await progress(.init(stage: 1, fraction: nil, title: title))
        if let decoder = executable("ffmpeg") {
            let mapping = await Self.audioMapping(for: source)
            try await LocalSpeechProcess().run(decoder, ["-nostdin", "-v", "error", "-protocol_whitelist", "file,pipe", "-i", input] + mapping +
                                               ["-ac", "1", "-ar", "16000", "-c:a", "pcm_s16le", wav.path],
                                               failure: "Could not read audio from this file")
        } else if #available(macOS 26, *) {
            try await Self.decodeAudio(source, to: wav)
        } else { throw Scribe.Failure.said("This audio format needs ffmpeg") }
        await progress(.init(stage: 4, fraction: nil, title: title))
        return try await recognize(wav, in: directory, title: title)
    }

    /// A clean Mac can transcribe its recordings without a separate media converter.
    @available(macOS 26, *)
    static func decodeAudio(_ source: URL, to wav: URL) async throws {
        let asset = AVURLAsset(url: source)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        guard let first = tracks.first else { throw Scribe.Failure.said("This file has no audio track") }
        var selected = [first]
        if tracks.count > 1, try await !asset.load(.availableMediaCharacteristicsWithMediaSelectionOptions).contains(.audible) {
            var enabled: [AVAssetTrack] = []
            for track in tracks where try await track.load(.isEnabled) { enabled.append(track) }
            if !enabled.isEmpty { selected = enabled }
        }
        let reader = try AVAssetReader(asset: asset)
        let pcm = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true)!
        let output = AVAssetReaderAudioMixOutput(audioTracks: selected, audioSettings: pcm.settings)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw Scribe.Failure.said("Cannot read this audio format") }
        let provider = reader.outputProvider(for: output)
        let file = try AVAudioFile(forWriting: wav, settings: pcm.settings, commonFormat: .pcmFormatInt16, interleaved: true)
        try reader.start()
        defer { reader.cancelReading() }
        while let piece = try await provider.next() {
            try Task.checkCancellation()
            try piece.withUnsafeSampleBuffer { sample in
                let count = CMSampleBufferGetNumSamples(sample)
                guard count > 0, let buffer = AVAudioPCMBuffer(pcmFormat: pcm, frameCapacity: AVAudioFrameCount(count)) else { return }
                buffer.frameLength = AVAudioFrameCount(count)
                guard CMSampleBufferCopyPCMDataIntoAudioBufferList(sample, at: 0, frameCount: Int32(count), into: buffer.mutableAudioBufferList) == noErr else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                try file.write(from: buffer)
            }
        }
        try Task.checkCancellation()
        guard reader.status == .completed else { throw reader.error ?? CocoaError(.fileReadCorruptFile) }
    }

    /// Notch recordings can have two simultaneously enabled tracks: Mac audio and microphone.
    /// Movies with selectable languages/commentary keep the usual single-track transcription.
    static func audioMapping(for source: URL) async -> [String] {
        let primary = ["-map", "0:a:0"]
        guard ["mp4", "mov", "m4a", "m4v"].contains(source.pathExtension.lowercased()) else { return primary }
        let asset = AVURLAsset(url: source)
        guard let tracks = try? await asset.loadTracks(withMediaType: .audio), tracks.count > 1,
              let options = try? await asset.load(.availableMediaCharacteristicsWithMediaSelectionOptions),
              !options.contains(.audible) else { return primary }
        var enabled: [Int] = []
        for (index, track) in tracks.enumerated() {
            guard let active = try? await track.load(.isEnabled) else { return primary }
            if active { enabled.append(index) }
        }
        return audioMapping(forEnabledTracks: enabled)
    }

    static func audioMapping(forEnabledTracks enabled: [Int]) -> [String] {
        guard enabled.count > 1 else { return ["-map", "0:a:\(enabled.first ?? 0)"] }
        let inputs = enabled.map { "[0:a:\($0)]" }.joined()
        return ["-filter_complex", inputs + "amix=inputs=\(enabled.count):duration=longest:dropout_transition=0[voice]", "-map", "[voice]"]
    }

    func transcribeMicrophonePCM(_ file: URL) async throws -> Transcript {
        if let issue = dictationSetupIssue { throw Scribe.Failure.said(issue) }
        // The microphone already recorded mono 16 kHz PCM. Keep the engine's files in the same private session.
        let directory = file.deletingLastPathComponent().appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: directory) }
        return try await recognize(file, in: directory, title: "Dictation")
    }

    private func recognize(_ wav: URL, in directory: URL, title: String) async throws -> Transcript {
        guard let runner = executable(command), let weights = model.file else { throw Scribe.Failure.said("Local transcription tools unavailable") }
        let output = directory.appending(path: "transcript")
        var arguments = ["-m", weights.path, "-f", wav.path, "-otxt", "-of", output.path]
        if model.engine == .whisper { arguments += ["-l", "auto"] }
        let log = directory.appending(path: "engine.log")
        try Data().write(to: log)
        let diagnostics = try FileHandle(forWritingTo: log)
        defer { try? diagnostics.close() }
        do {
            try await LocalSpeechProcess().run(runner, arguments, failure: "Could not transcribe with the selected model file", diagnostics: diagnostics)
        } catch let error as Scribe.Failure {
            // whisper.cpp may abort when Metal cannot allocate a buffer, even though this model fits on the CPU.
            let reader = try FileHandle(forReadingFrom: log)
            defer { try? reader.close() }
            let end = try reader.seekToEnd()
            try reader.seek(toOffset: end > 16384 ? end - 16384 : 0)
            let tail = String(decoding: try reader.read(upToCount: 16384) ?? Data(), as: UTF8.self).lowercased()
            guard model.engine == .whisper, tail.contains("failed to allocate metal buffer") || tail.contains("ggml_metal_buffer_init: error: failed to allocate") else { throw error }
            try Task.checkCancellation()
            try await LocalSpeechProcess().run(runner, arguments + ["-ng"], failure: "Could not transcribe with the selected model file")
        }
        let text = try String(contentsOf: output.appendingPathExtension("txt"), encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        try Task.checkCancellation()
        return Transcript(title: title, fullText: text, turns: [])
    }
}

/// Wait for the actual exit even on STOP, so cleanup cannot race a child still writing a temporary file.
final class LocalSpeechProcess: @unchecked Sendable {
    private let process = Process()
    private let lock = NSLock()
    private var cancelled = false

    func run(_ executable: URL, _ arguments: [String], failure: String, diagnostics: FileHandle = .nullDevice) async throws {
        let status: Int32 = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                lock.withLock {
                    guard !cancelled else { return continuation.resume(throwing: CancellationError()) }
                    process.executableURL = executable
                    process.arguments = arguments
                    process.standardInput = FileHandle.nullDevice
                    process.standardOutput = FileHandle.nullDevice
                    process.standardError = diagnostics
                    process.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
                    do { try process.run() } catch { continuation.resume(throwing: Scribe.Failure.said(failure)) }
                }
            }
        } onCancel: {
            self.lock.withLock {
                self.cancelled = true
                Self.stop(self.process)
            }
        }
        try Task.checkCancellation()
        guard status == 0 else { throw Scribe.Failure.said(failure) }
    }

    /// Give the decoder time to remove its temporary files. A tool that ignores TERM must still
    /// release its model and let the next recording start. Only signal the child we launched.
    static func stop(_ process: Process) {
        guard process.isRunning else { return }
        process.terminate()
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1.5) {
            if process.isRunning { _ = Darwin.kill(process.processIdentifier, SIGKILL) }
        }
    }
}
