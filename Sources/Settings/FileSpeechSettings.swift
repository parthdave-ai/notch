import SwiftUI

struct FileSpeechSettings: View {
    let transcribe: Transcribe
    @AppStorage(Prefs.speakers) private var speakers = true
    @State private var installed: [RecordingModel] = []
    @State private var issue: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text("MODEL")
                Spacer()
                Menu(transcribe.model.label(scribeName: transcribe.scribeName)) {
                    ForEach(choices, id: \.self) { model in
                        Button { select(model) } label: {
                            if model == transcribe.model {
                                Label(model.label(scribeName: transcribe.scribeName), systemImage: "checkmark")
                            } else { Text(model.label(scribeName: transcribe.scribeName)) }
                        }
                    }
                    Divider()
                    SpeechDownloadOptions(installed: installed) { model in select(model) }
                    Divider()
                    ForEach([RecordingModel.Engine.whisper, .parakeet], id: \.self) { engine in
                        Button("Choose " + engine.name + " model file…") { transcribe.chooseWeights(for: engine, onSelect: select) }
                    }
                }
                .menuStyle(.borderlessButton)
                .lineLimit(1).truncationMode(.middle)
                .help(transcribe.model.label(scribeName: transcribe.scribeName))
                .accessibilityLabel("File transcription model, " + transcribe.model.label(scribeName: transcribe.scribeName))
            }
            SpeechDownloadStatus()
            if let issue { Text(issue).foregroundStyle(amber).lineLimit(nil) }
            if transcribe.model.provider.supportsSpeakers {
                Toggle("Identify speakers", isOn: $speakers).toggleStyle(.switch)
            } else {
                caption(Text("Links and speaker labels use Scribe."))
            }
        }
        .padding(.horizontal, 8)
        .task(id: SpeechModelDownloads.shared.revision) {
            let models = await RecordingModel.installed()
            guard !Task.isCancelled else { return }
            installed = models
            await transcribe.identifyScribe()
        }
    }

    private var choices: [RecordingModel] {
        var choices = [.scribe] + installed
        if !choices.contains(transcribe.model) { choices.append(transcribe.model) }
        return choices
    }

    private func select(_ model: RecordingModel) {
        SpeechModelDownloads.shared.cancel()
        issue = model.provider.setupIssue
        if issue == nil { transcribe.select(model) }
    }
}
