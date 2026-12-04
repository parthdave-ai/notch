import SwiftUI

@MainActor @Observable final class SpeechModelDownloads {
    static let shared = SpeechModelDownloads()
    private(set) var active: SpeechModelAsset?
    private(set) var percent = 0
    private(set) var message: String?
    private(set) var revision = 0
    @ObservationIgnored private var task: Task<Void, Never>?
    private var generation = UUID()
    private let directory: URL
    private let helper: URL?

    init(directory: URL = SpeechModelAsset.directory, helper: URL? = Bundle.main.url(forAuxiliaryExecutable: "NotchModelDownload")) {
        self.directory = directory
        self.helper = helper
    }

    func cancel() {
        generation = UUID()
        task?.cancel()
        task = nil
        active = nil
        message = nil
    }

    func select(_ asset: SpeechModelAsset, ready: @escaping @MainActor (RecordingModel) -> Void) {
        cancel()
        let token = generation
        let destination = directory.appending(path: asset.filename)
        let model = RecordingModel(engine: asset == .whisper ? .whisper : .parakeet, file: destination)
        if (try? destination.resourceValues(forKeys: [.fileSizeKey]).fileSize) == Int(asset.bytes) { ready(model); return }
        active = asset
        percent = 0
        task = Task {
            let staging = directory.appending(path: ".download-" + token.uuidString)
            defer {
                try? FileManager.default.removeItem(at: staging)
                if generation == token { active = nil; task = nil }
            }
            do {
                try Task.checkCancellation()
                try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                let progress = Task {
                    while !Task.isCancelled && generation == token {
                        if let text = try? String(contentsOf: staging.appending(path: "progress"), encoding: .utf8), let value = Int(text) { percent = value }
                        try? await Task.sleep(for: .milliseconds(180))
                    }
                }
                defer { progress.cancel() }
                guard let helper else { throw CocoaError(.fileNoSuchFile) }
                let details = staging.appending(path: "error.txt")
                try Data().write(to: details)
                let errors = try FileHandle(forWritingTo: details)
                defer { try? errors.close() }
                try await LocalSpeechProcess().run(helper, [asset.rawValue, staging.path], failure: "Could not download the model", diagnostics: errors)
                try Task.checkCancellation()
                guard generation == token else { return }
                let verified = staging.appending(path: asset.filename)
                if FileManager.default.fileExists(atPath: destination.path) {
                    _ = try FileManager.default.replaceItemAt(destination, withItemAt: verified)
                } else { try FileManager.default.moveItem(at: verified, to: destination) }
                revision += 1
                ready(model)
            } catch {
                if generation == token && !Task.isCancelled {
                    let detail = (try? String(contentsOf: staging.appending(path: "error.txt"), encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
                    let reason = detail.flatMap { $0.isEmpty ? nil : String($0.prefix(280)) } ?? error.localizedDescription
                    message = asset.title + " download failed. " + reason + " Select it again to retry."
                }
            }
        }
    }
}

struct SpeechDownloadOptions: View {
    let installed: [RecordingModel]
    let select: (RecordingModel) -> Void
    var body: some View {
        ForEach(SpeechModelAsset.allCases, id: \.self) { asset in
            if !installed.contains(where: { $0.file == SpeechModelAsset.directory.appending(path: asset.filename) }) {
                Button("Download " + asset.title + " · " + ByteCountFormatter.string(fromByteCount: asset.bytes, countStyle: .decimal)) {
                    SpeechModelDownloads.shared.select(asset, ready: select)
                }
            }
        }
    }
}

struct SpeechDownloadStatus: View {
    private let downloads = SpeechModelDownloads.shared
    var body: some View {
        if let active = downloads.active {
            HStack {
                Text(downloads.percent == 100 ? "Verifying " + active.title + "…" : "Downloading " + active.title + " · " + String(downloads.percent) + "%")
                Spacer()
                Button("Cancel") { downloads.cancel() }.buttonStyle(.borderless)
            }
            ProgressView(value: Double(downloads.percent), total: 100)
        } else if let message = downloads.message { Text(message).foregroundStyle(amber).fixedSize(horizontal: false, vertical: true) }
    }
}
