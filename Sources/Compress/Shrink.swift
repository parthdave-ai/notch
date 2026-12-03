import AppKit

/// COMPRESS for a video dropped on the notch: the video in hand and what each size would make of it, the copy being
/// written, and the copy just made. The work itself is `Compress`'s. Like `Transcribe`, it lives outside the panel's
/// views, which are thrown away each time the panel closes.
@MainActor @Observable final class Shrink {
    /// A video that was dropped, while the notch asks what to do with it.
    struct Video: Equatable {
        let file: URL
        let bytes: Int
        let facts: Compress.Facts
        var sizes: [Preset: Int] = [:]   // what each copy would weigh, in bytes, as each guess arrives
        var unavailableEstimates: Set<Preset> = []
    }

    /// The copy just made.
    struct Made: Equatable {
        let file: URL
        let bytes: Int
        let saved: Int     // how much smaller than the original, in percent
        let since = Date()
    }

    var asking: Video?                  // the notch shows its choices for this one
    var working: Transcribe.Working?    // the copy being written, as the notch's meter shows it
    var done: Made?                     // the copy just made, until it has been looked at

    @ObservationIgnored var say: (String) -> Void = { _ in }   // shows a short line under the notch
    @ObservationIgnored private var inspection: Task<Void, Never>?
    @ObservationIgnored private var film: Compress.Film?        // shared by the estimates while this offer is visible
    // STOP frees the chooser immediately. The cancelled writer still owns its staging folder until it exits.
    @ObservationIgnored private var jobs: [Int: Task<Void, Never>] = [:]
    @ObservationIgnored private var estimates: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var generation = 0              // numbers each job so a stopped job's cleanup never clears a newer one
    @ObservationIgnored private var shuttingDown = false
    @ObservationIgnored private var fade: Task<Void, Never>?    // the clock of `done`
    @ObservationIgnored private var pressMonitor: Any?          // global left-mouse monitor, installed once

    /// How long the copy just made stays on the notch when nobody comes to look, in seconds.
    private static let stay = 30.0

    nonisolated init() {}   // nothing to set up, so the app delegate can make one before the app is running

    var isRunning: Bool { !jobs.isEmpty || !estimates.isEmpty }

    /// The one video in what `board` carries that can be compressed. Nil for several files, for sound, for a link,
    /// and while a copy is being written: one at a time.
    func video(on board: NSPasteboard) -> URL? {
        let carried = (board.readObjects(forClasses: [NSURL.self]) as? [URL]) ?? []
        guard !shuttingDown, jobs[generation] == nil, carried.count == 1, let file = carried.first, file.isFileURL, Preset.reads(file) else { return nil }
        return file
    }

    /// A video was dropped on the notch. Open its tracks once for the chooser and any estimates it requests.
    /// `otherwise` runs instead when the Mac cannot read the file as a video after all.
    func offer(_ file: URL, otherwise: @escaping () -> Void) {
        guard !shuttingDown, jobs[generation] == nil else { return }
        dismiss()
        inspection = Task {
            defer { if !Task.isCancelled { inspection = nil } }
            guard let film = try? await Compress.Film(file) else {
                if !Task.isCancelled { otherwise() }
                return
            }
            guard !Task.isCancelled else { return }
            self.film = film
            asking = Video(file: file, bytes: Shrink.weight(of: file), facts: film.facts)
        }
    }

    /// The visible size chooser owns this task. Leaving it cancels pending encoder trials.
    func estimateSizes(for file: URL) async {
        guard !shuttingDown, let film, asking?.file == file else { return }
        let id = UUID()
        let estimate = Task {
            defer { estimates[id] = nil }
            for preset in [Preset.whatsapp, .balanced, .best] {
                guard !Task.isCancelled, asking?.file == file else { return }
                if asking?.sizes[preset] != nil || asking?.unavailableEstimates.contains(preset) == true { continue }
                let size = try? await Compress.estimate(film, as: preset)
                guard !Task.isCancelled, asking?.file == file else { return }
                if let size { asking?.sizes[preset] = size }
                else { asking?.unavailableEstimates.insert(preset) }
            }
        }
        estimates[id] = estimate
        await withTaskCancellationHandler { await estimate.value } onCancel: { estimate.cancel() }
    }

    /// One of the sizes was pressed: the choices fold into the working notch, and the copy is written next to the
    /// original, or in Downloads when that folder cannot be written to.
    func compress(_ preset: Preset) {
        guard !shuttingDown, let video = asking, jobs[generation] == nil else { return }
        dismiss()
        var beside = video.file
        if !FileManager.default.isWritableFile(atPath: video.file.deletingLastPathComponent().path),
           let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first {
            beside = downloads.appendingPathComponent(video.file.lastPathComponent)
        }
        generation += 1
        let mine = generation
        working = Transcribe.Working(stage: "COMPRESSING", fraction: 0, title: video.file.deletingPathExtension().lastPathComponent)
        // Without this, macOS slows the work many times over once nothing of Notch's is on screen.
        let awake = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Compressing")
        jobs[mine] = Task {
            defer {
                ProcessInfo.processInfo.endActivity(awake)
                jobs[mine] = nil
                if self.generation == mine { working = nil }
            }
            do {
                let copy = try await Compress.run(video.file, beside: beside, as: preset) { now in
                    if self.generation == mine { self.working?.fraction = now }
                }
                guard self.generation == mine else { return }
                if let copy {
                    show(Made(file: copy.file, bytes: copy.bytes, saved: Preset.saved(copy.bytes, of: video.bytes)))
                } else {
                    say("NO SMALLER COPY MADE")
                }
            } catch {
                if self.generation == mine {
                    if Task.isCancelled { say("STOPPED") } else {
                        Log.failed(.capture, "COMPRESS could not make the smaller copy", error: error)
                        say((error as? Compress.Failure) == .chatSizeLimit ? "COPY EXCEEDS CHAT SIZE LIMIT" : "COMPRESS FAILED")
                    }
                }
            }
        }
    }

    /// STOP COMPRESSING, or Notch quitting: ends the work and removes the unfinished copy. The original is never touched.
    func stop() {
        guard let job = jobs[generation] else { return }
        generation += 1
        job.cancel()
        working = nil   // the notch folds at once
        say("STOPPED")
    }

    /// Quitting also waits for a writer previously stopped from the meter to remove its staging folder.
    func stopAndWait() async {
        shuttingDown = true
        dismiss()
        stop()
        for job in jobs.values { await job.value }
        for estimate in estimates.values { await estimate.value }
    }

    /// The pointer left the notch: the choices fold, and a copy that has been looked at goes. One that only just
    /// appeared stays: the notch narrowing under a resting pointer is not the pointer leaving.
    func left() {
        dismissOffer()
        if let done, Date().timeIntervalSince(done.since) > 1 { clear() }
    }

    /// Takes the choices and the last copy off the notch: something else is to be shown.
    func dismiss() {
        dismissOffer()
        clear()
    }

    private func dismissOffer() {
        asking = nil
        inspection?.cancel()
        inspection = nil
        film = nil
        for estimate in estimates.values { estimate.cancel() }
    }

    /// SHOW IN FINDER: the copy, selected in its folder.
    func reveal() {
        guard let done else { return }
        NSWorkspace.shared.activateFileViewerSelecting([done.file])
        clear()
    }

    /// A press anywhere else on the Mac folds the choices, as moving away does: a drop can leave the pointer where
    /// the notch never hears it leave.
    func watchPresses() {
        guard pressMonitor == nil else { return }
        pressMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in
            MainActor.assumeIsolated {   // macOS hands these over on the main thread
                guard let self, self.asking != nil || self.inspection != nil else { return }
                self.dismiss()
            }
        }
    }

    private func show(_ made: Made) {
        done = made
        fade = Task {
            try? await Task.sleep(for: .seconds(Shrink.stay))
            if !Task.isCancelled { done = nil }
        }
    }

    private func clear() {
        fade?.cancel()
        done = nil
    }

    /// How many bytes `file` holds.
    private static func weight(of file: URL) -> Int {
        ((try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? Int) ?? 0
    }
}
