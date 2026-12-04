import SwiftUI

struct DictationModelMenu: View {
    var dictation: Dictation? = nil
    @AppStorage(Prefs.dictationModel) private var saved = "apple"
    @AppStorage(Prefs.transcriptionModel) private var recordingChoice = "scribe"
    @State private var installed: [RecordingModel] = []
    @State private var scribeName: String?
    @State private var issue: String?
    private var listening: Dictation? {
        guard let dictation, dictation.started != nil else { return nil }
        return dictation
    }
    private var selected: DictationModel { listening?.activeModel ?? DictationModel(saved: saved) }
    private var modelLabel: String { listening?.modelName ?? selected.label(scribeName: scribeName) }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text("MODEL").font(mono(11)).foregroundStyle(listening == nil ? Color.primary : gray)
                Spacer(minLength: 4)
                Menu {
                    option(.apple)
                    option(.local(.scribe))
                    ForEach(fileModels, id: \.self) { model in option(.local(model)) }
                    Divider()
                    SpeechDownloadOptions(installed: installed) { model in select(.local(model)) }
                    Divider()
                    ForEach([RecordingModel.Engine.whisper, .parakeet], id: \.self) { engine in
                        Button("Choose " + engine.name + " model file…") {
                            (NSApp.delegate as? AppDelegate)?.transcribe.chooseWeights(for: engine) { select(.local($0)) }
                        }
                    }
                } label: { Text(modelLabel).font(mono(11)).lineLimit(1).truncationMode(.middle) }
                .menuStyle(.borderlessButton)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel("Dictation model, " + modelLabel)
                .help(listening == nil ? "Choose the dictation model" : "Change the model while listening")
            }
            SpeechDownloadStatus()
            if let issue { Text(issue).font(mono(10)).foregroundStyle(amber).lineLimit(nil) }
        }
        .padding(.horizontal, 8).padding(.bottom, 4)
        .task(id: SpeechModelDownloads.shared.revision) {
            let models = await RecordingModel.installed()
            guard !Task.isCancelled else { return }
            installed = models
            let name = await Scribe.ModelInfo.shared.name()
            if !Task.isCancelled { scribeName = name }
        }
    }

    private var fileModels: [RecordingModel] {
        var choices = installed
        let recording = RecordingModel(saved: recordingChoice)
        if recording.engine != .scribe, !choices.contains(recording) { choices.append(recording) }
        if case .local(let model) = selected, model.engine != .scribe, !choices.contains(model) { choices.append(model) }
        return choices
    }

    private func option(_ model: DictationModel) -> some View {
        Button {
            select(model)
        } label: {
            if model == selected { Label(model.label(scribeName: scribeName), systemImage: "checkmark") }
            else { Text(model.label(scribeName: scribeName)) }
        }
    }

    private func select(_ model: DictationModel) {
        SpeechModelDownloads.shared.cancel()
        if case .local(let recording) = model, let problem = recording.provider.dictationSetupIssue { issue = problem; return }
        issue = nil
        if let listening { listening.switchModel(to: model) }
        else {
            saved = model.saved
            dictation?.prepareNextAppleSession()
        }
    }
}
