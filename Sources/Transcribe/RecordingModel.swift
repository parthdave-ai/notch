import Foundation

/// The preference and each queued recording hold this value. Switching models never changes a job in flight.
struct RecordingModel: Hashable {
    enum Engine: String, CaseIterable {
        case scribe, whisper, parakeet

        var name: String {
            switch self {
            case .scribe: "Scribe"
            case .whisper: "Whisper"
            case .parakeet: "Parakeet"
            }
        }
    }

    let engine: Engine
    let file: URL?
    static let scribe = RecordingModel(engine: .scribe, file: nil)

    init(engine: Engine, file: URL?) {
        self.engine = engine
        self.file = file
    }

    init(saved: String?) {
        let parts = (saved ?? "").split(separator: ":", maxSplits: 1)
        if parts.count == 2, let engine = Engine(rawValue: String(parts[0])), engine != .scribe, parts[1].hasPrefix("/") {
            self.init(engine: engine, file: URL(filePath: String(parts[1])))
        } else {
            self = .scribe
        }
    }

    var saved: String { file.map { engine.rawValue + ":" + $0.path } ?? engine.rawValue }

    func label(scribeName: String?) -> String {
        guard let file else { return scribeName ?? "Scribe · model unreported" }
        if let asset = SpeechModelAsset.allCases.first(where: { $0.filename == file.lastPathComponent }) { return asset.title }
        var name = file.deletingPathExtension().lastPathComponent
        if name.hasPrefix("ggml-") { name.removeFirst(5) }
        if name.lowercased().hasPrefix(engine.rawValue + "-") { name.removeFirst(engine.rawValue.count + 1) }
        return engine.name + " " + name
    }

    var provider: any RecordingTranscriber {
        switch engine {
        case .scribe: ScribeTranscriber()
        case .whisper, .parakeet: FileTranscriber(model: self)
        }
    }

    /// A shallow scan only when the chooser opens. Models elsewhere can be selected with the file picker.
    static func installed() async -> [Self] {
        await Task.detached(priority: .utility) {
            installed(in: SpeechModelAsset.directory) + installed(in: FileManager.default.homeDirectoryForCurrentUser.appending(path: "whisper-models"))
        }.value
    }

    static func installed(in directory: URL) -> [Self] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isRegularFileKey], options: .skipsHiddenFiles)) ?? []
        return files.sorted { $0.lastPathComponent < $1.lastPathComponent }.compactMap { file in
            let name = file.lastPathComponent.lowercased()
            guard name.hasSuffix(".bin"), (try? file.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { return nil }
            if name.hasPrefix("ggml-parakeet-") { return Self(engine: .parakeet, file: file) }
            guard ["tiny", "base", "small", "medium", "large"].contains(where: { name.hasPrefix("ggml-" + $0) }) else { return nil }
            return Self(engine: .whisper, file: file)
        }
    }
}

protocol RecordingTranscriber: Sendable {
    var supportsLinks: Bool { get }
    var supportsSpeakers: Bool { get }
    var setupIssue: String? { get }
    var dictationSetupIssue: String? { get }
    func transcribeMicrophonePCM(_ file: URL) async throws -> Transcript
    func transcribe(_ input: String, speakers: Bool, progress: @escaping @MainActor (Scribe.Line.Progress) -> Void) async throws -> Transcript
}

extension RecordingTranscriber {
    var dictationSetupIssue: String? { setupIssue }
    func transcribeMicrophonePCM(_ file: URL) async throws -> Transcript {
        try await transcribe(file.path, speakers: false) { _ in }
    }
}

private struct ScribeTranscriber: RecordingTranscriber {
    let supportsLinks = true, supportsSpeakers = true
    var setupIssue: String? { Scribe.program == nil ? "TRANSCRIBE NEEDS THE SCRIBE APP" : nil }
    func transcribe(_ input: String, speakers: Bool, progress: @escaping @MainActor (Scribe.Line.Progress) -> Void) async throws -> Transcript {
        try await Scribe.transcribe(input, speakers: speakers, progress: progress)
    }
}
