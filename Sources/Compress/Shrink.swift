import AppKit

/// Dropped files, unanswered choices and exports belong to the controller, so they survive panel changes.
@MainActor @Observable final class Shrink {
    struct Video: Equatable, Identifiable {
        let id = UUID()
        let files: [URL]
        var file: URL { files[0] }
        var movies: [URL] { files.filter(Preset.reads) }
        var bytes = 0
        var facts: Compress.Facts?
        var unreadable = false
        var choosing = false
        var sizes: [Preset: Int] = [:]
        var unavailableEstimates: Set<Preset> = []
    }

    struct Made: Equatable {
        let file: URL
        let bytes: Int
        let saved: Int
        let since = Date()
    }

    private struct Export {
        let file: URL
        let preset: Preset
    }

    private(set) var asking: Video?
    private(set) var working: Transcribe.Working?
    private(set) var done: Made?
    private(set) var pending: [[URL]] = []
    private(set) var copies: [Made] = []
    private(set) var attempted = 0
    @ObservationIgnored var say: (String) -> Void = { _ in }
    @ObservationIgnored private var inspection: Task<Void, Never>?
    @ObservationIgnored private var film: Compress.Film?
    @ObservationIgnored private var waiting: [Export] = []
    // A cancelled writer owns its private staging folder until it exits.
    @ObservationIgnored private var jobs: [Int: Task<Void, Never>] = [:]
    @ObservationIgnored private var estimates: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var shuttingDown = false
    @ObservationIgnored private var fade: Task<Void, Never>?

    nonisolated init() {}

    var isRunning: Bool { !jobs.isEmpty || !estimates.isEmpty || inspection != nil }

    /// Show the choice synchronously. Looking up tracks may require an iCloud download.
    func offer(_ files: [URL]) {
        guard !shuttingDown, files.contains(where: Preset.reads) else { return }
        guard asking == nil else {
            pending.append(files)
            return
        }
        let video = Video(files: files)
        asking = video
        guard files.count == 1 else { return }
        inspection = Task {
            let inspected = try? await Compress.Film(video.file)
            guard !Task.isCancelled, asking?.id == video.id else { return }
            inspection = nil
            film = inspected
            asking?.facts = inspected?.facts
            asking?.bytes = Shrink.weight(of: video.file)
            asking?.unreadable = inspected == nil
        }
    }

    func chooseSize(_ id: UUID, showing: Bool) {
        guard asking?.id == id else { return }
        asking?.choosing = showing
    }

    func dismiss(_ id: UUID) {
        guard asking?.id == id else { return }
        inspection?.cancel()
        inspection = nil
        for estimate in estimates.values { estimate.cancel() }
        film = nil
        asking = nil
        if !pending.isEmpty { offer(pending.removeFirst()) }
    }

    /// Leaving the size chooser cancels trials. Repeated drops of the same path have distinct IDs.
    func estimateSizes(for id: UUID) async {
        guard !shuttingDown, let film, asking?.id == id else { return }
        let token = UUID()
        let estimate = Task {
            defer { estimates[token] = nil }
            for preset in [Preset.whatsapp, .balanced, .best] {
                guard !Task.isCancelled, asking?.id == id else { return }
                if asking?.sizes[preset] != nil || asking?.unavailableEstimates.contains(preset) == true { continue }
                let size = try? await Compress.estimate(film, as: preset)
                guard !Task.isCancelled, asking?.id == id else { return }
                if let size { asking?.sizes[preset] = size }
                else { asking?.unavailableEstimates.insert(preset) }
            }
        }
        estimates[token] = estimate
        await withTaskCancellationHandler { await estimate.value } onCancel: { estimate.cancel() }
    }

    func transcribe(_ id: UUID, with transcribe: Transcribe) {
        guard let video = asking, video.id == id, transcribe.take(video.files) else { return }
        dismiss(id)
    }

    func compress(_ preset: Preset, for id: UUID) {
        guard !shuttingDown, let video = asking, video.id == id, !video.unreadable else { return }
        waiting += video.movies.map { Export(file: $0, preset: preset) }
        dismiss(id)
        if working != nil {
            working?.count += video.movies.count
            return
        }
        clear()
        generation += 1
        let mine = generation
        startNext()
        let awake = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Compressing")
        jobs[mine] = Task {
            defer {
                ProcessInfo.processInfo.endActivity(awake)
                jobs[mine] = nil
            }
            while !waiting.isEmpty, generation == mine, !Task.isCancelled {
                let item = waiting.removeFirst()
                await export(item, generation: mine)
                guard generation == mine else { return }
                if !waiting.isEmpty { startNext() }
            }
            guard generation == mine else { return }
            working = nil
            if let last = copies.last {
                done = last
                fade = Task {
                    try? await Task.sleep(for: .seconds(30))
                    if !Task.isCancelled { clear() }
                }
            }
        }
    }

    private func startNext() {
        attempted += 1
        working = Transcribe.Working(stage: "COMPRESSING", fraction: 0,
                                     title: waiting[0].file.deletingPathExtension().lastPathComponent,
                                     number: attempted, count: attempted - 1 + waiting.count)
    }

    private func export(_ item: Export, generation mine: Int) async {
        var beside = item.file
        if !FileManager.default.isWritableFile(atPath: item.file.deletingLastPathComponent().path),
           let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first {
            beside = downloads.appendingPathComponent(item.file.lastPathComponent)
        }
        let bytes = Shrink.weight(of: item.file)
        do {
            let copy = try await Compress.run(item.file, beside: beside, as: item.preset) { now in
                if self.generation == mine { self.working?.fraction = now }
            }
            guard generation == mine else { return }
            if let copy {
                copies.append(Made(file: copy.file, bytes: copy.bytes, saved: Preset.saved(copy.bytes, of: bytes)))
            } else {
                say("NO SMALLER COPY MADE")
            }
        } catch {
            guard generation == mine, !Task.isCancelled else { return }
            Log.failed(.capture, "COMPRESS could not make the smaller copy", error: error)
            say((error as? Compress.Failure) == .chatSizeLimit ? "COPY EXCEEDS CHAT SIZE LIMIT" : "COMPRESS FAILED")
        }
    }

    func stop() {
        guard let job = jobs[generation] else { return }
        generation += 1
        waiting.removeAll()
        job.cancel()
        working = nil
        say("STOPPED")
    }

    func stopAndWait() async {
        shuttingDown = true
        pending.removeAll()
        let inspecting = inspection
        if let asking { dismiss(asking.id) }
        clear()
        stop()
        await inspecting?.value
        for job in jobs.values { await job.value }
        for estimate in estimates.values { await estimate.value }
    }

    /// Pointer exit only dismisses a completed result. The chooser has its own close control.
    func left() {
        if let done, Date().timeIntervalSince(done.since) > 1 { clear() }
    }

    func reveal() {
        guard done != nil else { return }
        NSWorkspace.shared.activateFileViewerSelecting(copies.map(\.file))
        clear()
    }

    private func clear() {
        fade?.cancel()
        done = nil
        copies.removeAll()
        attempted = 0
    }

    private static func weight(of file: URL) -> Int {
        ((try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? Int) ?? 0
    }
}
