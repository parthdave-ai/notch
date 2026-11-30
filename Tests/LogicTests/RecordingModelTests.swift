import Foundation
import Testing
@testable import Logic

@Test func recordingSelectionAndModelIdentity() {
    #expect(RecordingModel(saved: nil) == .scribe)
    #expect(RecordingModel(saved: "whisper:relative.bin") == .scribe)
    let model = RecordingModel(engine: .whisper, file: URL(filePath: "/models/a:b/ggml-large-v3.bin"))
    #expect(RecordingModel(saved: model.saved) == model)
    #expect(model.label(scribeName: "ignored") == "Whisper large-v3")
    #expect(RecordingModel.scribe.label(scribeName: nil).contains("unreported"))
    #expect(Scribe.model(inVersionLine: "scribe 3.3 (Parakeet Ultra)\n") == "Parakeet Ultra")
    #expect(Scribe.model(inVersionLine: "scribe 3.3") == nil)
    #expect(RecordingModel.scribe.provider.supportsLinks && RecordingModel.scribe.provider.supportsSpeakers)
    #expect(!model.provider.supportsLinks && !model.provider.supportsSpeakers)
}

@Test func localModelsDiscoverAndUseTheirOwnCommand() async throws {
    let root = FileManager.default.temporaryDirectory.appending(path: "notch-model-test-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    for name in ["ggml-large-v3.bin", "ggml-parakeet-tdt.bin", "vocabulary.bin", "notes.txt"] {
        try Data().write(to: root.appending(path: name))
    }
    let models = RecordingModel.installed(in: root)
    #expect(models.map(\.engine) == [.whisper, .parakeet])
    func tool(_ name: String, _ contents: String) throws {
        let url = root.appending(path: name)
        try ("#!/bin/sh\nset -eu\n" + contents + "\n").write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
    }
    try tool("ffmpeg", #"for last do :; done; touch "$last""#)
    for model in models {
        let command = model.engine == .whisper ? "whisper-cli" : "parakeet-cli"
        let args = model.engine == .whisper ? """
        test "$8" = "-l" && test "$9" = "auto"
        if [ "$#" -eq 9 ]; then echo "failed to allocate Metal buffer" >&2; exit 1; fi
        test "${10}" = "-ng"
        """ : #"test "$#" = "7""#
        try tool(command, """
        test "$1" = "-m" && test -f "$2" && test "$3" = "-f" && test -f "$4"
        test "$5" = "-otxt" && test "$6" = "-of"
        \(args)
        echo '\(command)' > "$7.txt"
        """)
        let provider = FileTranscriber(model: model, toolDirectories: [root])
        let result = try await provider.transcribe("/example/audio file.mp4", speakers: false) { _ in }
        #expect(result.fullText == command)
        #expect(result.title == "audio file")
        await #expect(throws: Scribe.Failure.self) {
            try await provider.transcribe("example-link", speakers: false) { _ in }
        }
    }
}

@Test func cancellingLocalSpeechStopsTheChild() async {
    let task = Task { try await LocalSpeechProcess().run(URL(filePath: "/bin/sleep"), ["10"], failure: "sleep") }
    try? await Task.sleep(for: .milliseconds(80))
    task.cancel()
    await #expect(throws: CancellationError.self) { try await task.value }
}
