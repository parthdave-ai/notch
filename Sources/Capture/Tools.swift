import AppKit
import ScreenCaptureKit
import AVFoundation

/// The three screen tools. The names double as the on/off tokens in Settings.
enum Tool: String {
    case shot = "SHOT", text = "TEXT", rec = "REC"
}

/// Runs the screen tools and holds what the notch shows about them. It lives outside the
/// panel's views because those are thrown away every time the panel closes.
@MainActor @Observable final class Tools {
    var status: String?     // one line under the closed notch, e.g. "COPIED 120 CHARS"
    var busy = false        // a region is being chosen or captured, or a recording's options are up; closes the panel and blocks a second tool
    private var session: Session?            // the recording being set up or running
    private var allowed = false              // Screen Recording permission has been seen granted
    private var asked = false                // the system's permission prompt was shown this launch
    private var saving: Task<Void, Never>?   // a stopped recording's file being finished
    @ObservationIgnored private var screenshots: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var finishingForQuit = false
    private var fade: Task<Void, Never>?     // the 2-second clock of the status line
    @ObservationIgnored private var delivery = CaptureDelivery()
    @ObservationIgnored private var recognition: Task<String, Never>?

    /// When the current recording started; nil when not recording.
    var recording: Date? { session?.started }
    var isRecording: Bool { session?.requestedAt != nil }
    /// When that recording was paused; nil while it runs.
    var paused: Date? { session?.paused }

    /// A capture has been accepted and still needs to publish its file.
    var working: Bool { isRecording || saving != nil || !screenshots.isEmpty }

    func owns(_ recording: Session) -> Bool { session === recording }

    nonisolated init() {}   // nothing to set up, so the app delegate can make one before the app is running

    /// A key in the panel or the strip, or a global shortcut, was pressed.
    func run(_ tool: Tool, fromShortcut: Bool = false) {
        guard !finishingForQuit else { return }
        // REC with a recording's options up starts it, and with it running stops it, even if REC was switched off meanwhile.
        if tool == .rec, let session {
            if let requestedAt = session.requestedAt {
                guard !fromShortcut || requestedAt.duration(to: .now) >= .milliseconds(300) else { return }
                Task { if owns(session) { await stop() } }
                return
            }
            session.start(to: desktop("Rec", "mp4"))
            busy = false   // SHOT and TEXT work while recording
            return
        }
        guard !busy, !(tool == .rec && saving != nil), !Prefs.isSwitchedOff(tool.rawValue) else { return }   // a tool switched off ignores its shortcut too; wait for a previous recording to finish saving
        // NSMouseInRect counts the screen's top edge as inside, where the pointer rests when pushed up to the notch.
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }) ?? NSScreen.main else { return }
        // Checking takes about 12 ms each time, so a yes is remembered until Notch quits.
        if !allowed, !CGPreflightScreenCaptureAccess() {
            // macOS lets an app see the screen only from its next start after the yes: a card offers the restart.
            if Permissions.screenNeedsRestart { return Restart.show(on: screen) }
            // macOS's question goes up once per launch at most, so it is not put up over and over.
            guard !asked else { return say("NEEDS SCREEN RECORDING") }
            asked = true
            // The very first time, macOS asks, and one plain line under the notch goes with its question.
            say(Permissions.state(of: .screen) == .notAsked ? "NOTHING LEAVES THIS MAC" : "NEEDS SCREEN RECORDING")
            guard CGRequestScreenCaptureAccess() else { return }
        }
        allowed = true

        // Listing the screens takes about 50 ms, so it runs while the rectangle is being dragged.
        // A recording lists them itself, later, once its own windows are up.
        let listing = tool == .rec ? nil : Task { try await SCShareableContent.current }
        // INCOGNITO in Settings: TEXT shows only a thin outline while dragging, and no line unless something went wrong.
        let incognito = tool == .text && UserDefaults.standard.bool(forKey: Prefs.incognito)
        busy = true
        Selection.pick(on: screen, stays: tool == .rec, incognito: incognito) { overlay, rect in
            guard !self.finishingForQuit else {
                listing?.cancel()
                overlay.close()
                return
            }
            guard let rect else {
                // Esc. For REC that is also Esc while the options are up; for SHOT and TEXT a running recording carries on.
                listing?.cancel()
                if tool == .rec { self.cancel() } else { self.busy = false }
                return
            }
            let region = Region(rect: rect, screen: screen)
            guard let listing else {
                overlay.onStart = { [weak tools = self] in tools?.run(.rec) }
                self.session = Session(region, frame: overlay, tools: self)
                return
            }
            let request = self.delivery.begin(clipboardChange: NSPasteboard.general.changeCount)
            self.recognition?.cancel()
            self.recognition = nil
            // A newer selection owns capture feedback even while an earlier OCR request is in flight.
            if self.status == "READING" { self.status = nil }
            let id = UUID()
            let capture = Task {
                defer { self.screenshots.removeValue(forKey: id) }
                let image: CGImage
                do { image = try await region.picture(in: try await listing.value) } catch { return self.fail(tool, error) }
                // The screen is free again. Saving, and reading a full screen of small text, can take
                // seconds; other tools stay usable meanwhile, and from here on `busy` may be theirs.
                self.busy = false
                if tool == .shot { await self.shoot(image, region, request) }
                else { await self.read(image, region, request, incognito: incognito) }
            }
            if tool == .shot { self.screenshots[id] = capture }
        }
    }

    private func shoot(_ image: CGImage, _ region: Region, _ request: CaptureDelivery.Request) async {
        let preferred = desktop("Shot", "png"), scale = region.screen.backingScaleFactor
        // Packing a full screen into a PNG takes about 0.1 s, so that, the file write and the card's
        // small picture (at most 712 pixels, like a recording's) all happen off the main thread.
        let saved = await Task.detached { () -> (URL, Data, CGImage?)? in
            guard let data = png(image, scale: scale) else { Log.failed(.capture, "a shot could not be made into a PNG"); return nil }
            let url: URL
            do {
                let fm = FileManager.default
                let folder = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: preferred, create: true)
                defer { try? fm.removeItem(at: folder) }
                let staged = folder.appending(path: "shot.png")
                try data.write(to: staged)
                url = try RecordingCopy.publish(staged, as: preferred)
            } catch { Log.failed(.capture, "a shot was not saved", error: error); return nil }
            let small = CGImageSourceCreateWithData(data as CFData, nil).flatMap {
                CGImageSourceCreateThumbnailAtIndex($0, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 712] as CFDictionary)
            }
            return (url, data, small)
        }.value
        guard delivery.isCurrent(request) else { return }
        guard let (url, data, small) = saved else { return say("SHOT FAILED") }
        let copy = Clipboard.autoCopy(.screenshot(data), unlessChangedSince: request.clipboardChange)
        let shown = Card.show(url, picture: small, title: "\(image.width) × \(image.height)", on: region.screen)
        if copy == .failed { say("SHOT SAVED · COPY FAILED") }
        else if !shown { say("SAVED TO DESKTOP") }
    }

    /// `incognito`: no READING and no COPIED line; NO TEXT FOUND is still said.
    private func read(_ image: CGImage, _ region: Region, _ request: CaptureDelivery.Request, incognito: Bool) async {
        if !incognito { say("READING", stays: true) }
        let scale = region.screen.backingScaleFactor
        let job = Task.detached { await recogniseScreenText(in: image, scale: scale) }
        recognition = job
        let text = await job.value
        guard delivery.isCurrent(request) else { return }
        recognition = nil
        guard !job.isCancelled else { return }
        guard !text.isEmpty else { return say("NO TEXT FOUND") }
        guard delivery.canCopy(request, clipboardChange: NSPasteboard.general.changeCount) else { return say("CLIPBOARD CHANGED") }
        // INCOGNITO: marked so clipboard managers leave it out, and gone again after 90 s (see `Clipboard`).
        let saved = incognito ? Clipboard.save() : []
        guard let count = Clipboard.put(text, incognito: incognito, before: saved) else { return say("COPY FAILED") }
        if incognito { Clipboard.restore(saved, after: 90, unlessChangedSince: count) }
        if !incognito { say("COPIED \(text.count) CHARS") }
    }

    /// Ends the recording and shows its card. Returns once the file is finished,
    /// also when an earlier call is the one finishing it.
    func stop(interrupted: Bool = false) async {
        if let session, session.requestedAt != nil {
            let stoppedDuringStart = session.started == nil && !interrupted
            self.session = nil
            let change = NSPasteboard.general.changeCount
            saving = Task {
                defer { saving = nil }
                let finished: URL?
                do { finished = try await session.end() }
                catch let error as Recorder.PartialAudio {
                    NSWorkspace.shared.activateFileViewerSelecting([error.file])
                    say("SAVED · AUDIO INTERRUPTED")
                    return
                }
                catch { say(RecordingEncoderFailure.message(for: error)); return }
                if let url = finished {
                    let copy = Clipboard.autoCopy(.recording(url), unlessChangedSince: change)
                    let asset = AVURLAsset(url: url), frames = AVAssetImageGenerator(asset: asset)   // the card's picture is the recording's first frame
                    frames.maximumSize = CGSize(width: 712, height: 712)   // pixels; plenty for a 174pt picture on a Retina screen
                    let seconds = (try? await asset.load(.duration).seconds) ?? 0
                    let length = seconds.isFinite ? max(0, Int(seconds)) : 0   // the file's own length, which is what will play
                    let shown = Card.show(url, picture: try? await frames.image(at: .zero).image, title: Format.duration(length), recording: true, on: session.region.screen)
                    if copy == .failed { say("REC SAVED · COPY FAILED") }
                    else if session.audioInterrupted { say("SAVED · AUDIO GAP") }
                    else if !shown { say(Card.isRecovered(url) ? "SAVED IN RECOVERY FOLDER" : "SAVED TO DESKTOP") }
                } else {
                    say(stoppedDuringStart ? "RECORDING CANCELED" : "REC FAILED")
                }
            }
        }
        await saving?.value
    }

    /// Each screenshot finishes independently even when a newer tool owns its feedback.
    func finishForQuit() async {
        finishingForQuit = true
        recognition?.cancel()
        await stop()
        for capture in Array(screenshots.values) { await capture.value }
    }

    /// Calls off a selection, or a recording that is being set up, and says why if there is a reason.
    func cancel(_ line: String? = nil) {
        if !isRecording { busy = false }   // a running recording does not hold `busy`; SHOT or TEXT might
        if let session {
            self.session = nil
            // Release the previous stream and encoder before a retry can open another one.
            saving = Task {
                defer { saving = nil }
                _ = try? await session.end()
            }
        }
        if let line { say(line) }
    }

    /// A tool could not do its job. Only REC failing ends the recording; SHOT and TEXT fail before they let go of `busy`.
    func fail(_ tool: Tool, _ error: Error) {
        let declined = (error as? SCStreamError)?.code == .userDeclined   // Screen Recording was refused: the person's choice
        if declined { allowed = false }   // Access can be revoked while Notch is running.
        // SHOT's and TEXT's failures go in the Mac's log here; REC's where they happen, in Session.
        if !declined, tool != .rec { Log.failed(.capture, "the screen could not be captured", error: error) }
        let failure = tool == .rec ? RecordingEncoderFailure.message(for: error) : "\(tool.rawValue) FAILED"
        let line = declined ? "NEEDS SCREEN RECORDING" : failure
        if tool == .rec { cancel(line) } else { busy = false; say(line) }
    }

    /// Shows one line under the closed notch for 2 seconds, or until the next line if it `stays`.
    /// Every part's lines come here (Swipe and Dictation pass theirs on), so they share one voice: capitals, a few
    /// words, what happened or what is needed, no exclamation marks. Short, too: the line is only as wide as the notch.
    func say(_ line: String, stays: Bool = false) {
        status = line
        fade?.cancel()   // the clock of the line this one replaces
        fade = stays ? nil : Task {
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { status = nil }
        }
    }

    /// A new file on the Desktop named like "Shot 2026-11-11 21.54.03.png", numbered if taken in the same second.
    private func desktop(_ name: String, _ type: String) -> URL {
        let stamp = DateFormatter()
        stamp.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let folder = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]
        let base = "\(name) \(stamp.string(from: Date()))"
        return folder.appendingPathComponent("\(base).\(type)")
    }
}
