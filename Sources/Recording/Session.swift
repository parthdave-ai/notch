import AppKit
import SwiftUI
import ScreenCaptureKit
import AVFoundation

/// One recording, from the options strip to the finished file: the choices made in the strip,
/// the windows around the region, and the recorder itself.
@MainActor @Observable final class Session {
    static let options = ["CAM", "MIC", "SOUND", "CLICKS"]
    let offered: [String]         // MIC stays available so a missing input can be explicitly switched off
    var switchedOn: Set<String>   // the strip remembers each explicit selection
    private(set) var requestedAt: ContinuousClock.Instant?
    private(set) var started: Date?     // begins when the file opens, and moves forward by each completed pause
    var paused: Date?      // when the pause key was pressed; nil while it records
    var shape = UserDefaults.standard.integer(forKey: Prefs.camShape)   // the camera tile's shape: 0 rectangle, 1 square, 2 circle; remembered
    struct Meter: Equatable {
        var level = 0.0
        var state = RecordingLevels.Reading.State.live

        mutating func update(_ reading: RecordingLevels.Reading) {
            let next = Meter(level: reading.level(after: level), state: reading.state)
            if next != self { self = next }
        }
    }

    private(set) var micMeter = Meter()
    private(set) var macMeter = Meter()
    private(set) var inputName = ""
    private(set) var audioInterrupted = false
    private var warning: String?
    let region: Region
    private let frame: Selection   // the dim and the white outline; the red frame once recording
    private let stage: Stage       // click marks and camera tile
    private let strip = NSPanel(floating: .zero, level: .strip)
    private unowned let tools: Tools
    private var starting: Task<Recorder?, Never>?   // end() waits for an in-flight start before shutting down the stream
    private var recorder: Recorder?                 // available to pause/resume once the file is open
    private var meter: Task<Void, Never>?
    private var clicks: Any?                     // the watch on mouse clicks, while recording
    private var dragOffset: CGPoint?             // pointer offset inside `strip` while dragging it

    /// Puts up the options for `region`. `frame` is the selection overlay that chose it, still on screen.
    init(_ region: Region, frame: Selection, tools: Tools) {
        (self.region, self.frame, self.tools) = (region, frame, tools)
        // Looked at as the strip appears, since a microphone or a camera can be plugged in or taken away at any time.
        // What was saved for a missing one stays as it was, for when it is back.
        let camera = Hardware.hasCamera
        offered = Session.options.filter { $0 != "CAM" || camera }
        switchedOn = Prefs.rememberedRecordingOptions(offered).filter { $0 == "MIC" || Session.permission($0) == .authorized }
        stage = Stage(over: region)
        stage.camera = switchedOn.contains("CAM")
        stage.clicks = switchedOn.contains("CLICKS")
        strip.contentView = FirstClickHost(rootView: Strip(tools: tools, session: self))

        // The strip goes 4pt under the region's corner brackets; above them when there is no room
        // below, and inside the region's bottom edge when there is no room above either (the notch hides the very top).
        // The window is as wide as the strip ever reaches; see `Strip`. Each option this Mac cannot offer moves it left
        // by one key, so the strip's own left edge is still under the region's when the camera is off.
        let size = CGSize(width: Strip.width, height: strip.contentView!.fittingSize.height), tall = size.height, screen = region.screen.frame, box = region.rect
        let missing = CGFloat(Session.options.count - offered.count) * Strip.option
        var spot = CGPoint(x: box.minX - 3 - Strip.fold - missing, y: box.maxY + 7)   // from the screen's top-left
        if spot.y + tall > screen.height {
            spot.y = box.minY - 7 - tall
            if spot.y < region.screen.safeAreaInsets.top { spot = CGPoint(x: box.minX + 6, y: box.maxY - 6 - tall) }
        }
        spot.x = max(0, min(spot.x, screen.width - size.width))
        strip.setFrame(CGRect(origin: CGPoint(x: screen.minX + spot.x, y: screen.maxY - spot.y - size.height), size: size), display: true)
        strip.orderFrontRegardless()
        if !switchedOn.contains("MIC") {
            tools.say(switchedOn.contains("SOUND") ? "MIC OFF · COMPUTER AUDIO ONLY" : "RECORDING WITHOUT AUDIO")
        } else if !switchedOn.contains("SOUND") { tools.say("MAC AUDIO OFF · MIC ONLY") }
    }

    /// MIC and CAM need the system's permission; the other options need none.
    private static let media: [String: AVMediaType] = ["MIC": .audio, "CAM": .video]
    private static func permission(_ option: String) -> AVAuthorizationStatus {
        media[option].map { AVCaptureDevice.authorizationStatus(for: $0) } ?? .authorized
    }

    /// A key in the strip was pressed.
    func toggle(_ option: String) {
        guard requestedAt == nil else { return }
        let permission = Session.permission(option)
        guard option == "MIC" || switchedOn.contains(option) || permission == .authorized else {
            let line = "NEEDS CAMERA"
            // Refused earlier: the system will not ask again, so the option stays off and the notch says why.
            guard permission == .notDetermined else { return tools.say(line) }
            // Asked for the first time, the system puts up its question. That would open underneath
            // the dim, so the recording is called off to make way for it.
            Session.media[option].map { AVCaptureDevice.requestAccess(for: $0) { _ in } }
            return tools.cancel(line)
        }
        switchedOn.formSymmetricDifference([option])
        UserDefaults.standard.set(switchedOn.contains(option), forKey: Prefs.option(option))
        if option == "CAM" { stage.camera = switchedOn.contains("CAM") }
        if option == "CLICKS" { stage.clicks = switchedOn.contains("CLICKS") }
    }

    /// START: the file begins at `url`, the dim lifts and the frame turns red.
    func start(to url: URL) {
        guard requestedAt == nil else { return }
        requestedAt = .now
        Quiet.end()   // Dictation may have muted the Mac before this recording started.
        Sound.heldBack = true
        frame.record()
        if switchedOn.contains("CLICKS") {
            clicks = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [stage] _ in
                MainActor.assumeIsolated { stage.mark(at: NSEvent.mouseLocation) }   // these always arrive on the main thread
            }
        }
        let mic = switchedOn.contains("MIC"), sound = switchedOn.contains("SOUND")
        let overlays = stage.captureWindowNumbers
        starting = Task {
            let recorder = Recorder()
            do {
                guard !Task.isCancelled else { return nil }
                if mic {
                    let permission = Session.permission("MIC")
                    let allowed = permission == .notDetermined ? await AVCaptureDevice.requestAccess(for: .audio) : permission == .authorized
                    guard !Task.isCancelled else { return nil }
                    guard allowed else {
                        if tools.owns(self) { tools.cancel("ALLOW MIC IN SETTINGS · OR TURN MIC OFF") }
                        return nil
                    }
                }
                let content = try await SCShareableContent.current
                guard !Task.isCancelled else { return nil }
                try await recorder.prepare(region, in: content, keeping: overlays, mic: mic, sound: sound) { [weak session = self] in
                    guard let session, session.tools.owns(session) else { return }
                    Task { if session.tools.owns(session) { await session.tools.stop(interrupted: true) } }
                }
                // Scene changes and fast stops can arrive while the stream is opening. end() owns teardown.
                guard !Task.isCancelled else { return recorder }
                let began = Date()
                try await recorder.start(to: url)
                guard !Task.isCancelled else { return recorder }
                started = began
                self.recorder = recorder
                startMeter(recorder)
                return recorder
            } catch {
                if !Task.isCancelled, tools.owns(self) {
                    if error is RecordingMicrophone.Unavailable || (error as? SCStreamError)?.code == .failedToStartMicrophoneCapture {
                        tools.cancel("MIC UNAVAILABLE · CHECK INPUT")
                        return recorder
                    }
                    if (error as? SCStreamError)?.code == .failedToStartAudioCapture {
                        tools.cancel("MAC AUDIO UNAVAILABLE · RETRY OR TURN MAC AUDIO OFF")
                        return recorder
                    }
                    if (error as? SCStreamError)?.code != .userDeclined {
                        Log.failed(.recording, "a recording could not start", error: error)
                    }
                    tools.fail(.rec, error)
                }
                return recorder
            }
        }
    }

    private func startMeter(_ recorder: Recorder) {
        let mic = switchedOn.contains("MIC"), mac = switchedOn.contains("SOUND")
        guard mic || mac else { return }
        meter = Task {
            while (try? await Task.sleep(for: .milliseconds(33))) != nil {
                let levels = recorder.readLevels()
                if mic { micMeter.update(levels.mic) }
                if mac { macMeter.update(levels.mac) }
                let changed = !inputName.isEmpty && inputName != levels.name
                if inputName != levels.name { inputName = levels.name }
                let issue: String?
                if micMeter.state == .missing { issue = "MIC LOST · RETRYING" }
                else if macMeter.state == .missing { issue = "MAC AUDIO LOST · RETRYING" }
                else if micMeter.state == .silent { issue = "MIC SILENT · CHECK MUTE" }
                else { issue = nil }
                if issue != warning {
                    if micMeter.state == .missing || macMeter.state == .missing { audioInterrupted = true }
                    warning = issue
                    tools.say(issue ?? "AUDIO RESTORED", stays: issue != nil)
                } else if changed && issue == nil { tools.say("MIC SWITCHED") }
            }
        }
    }

    private func stopMeter() {
        meter?.cancel()
        meter = nil
        if let warning, tools.status == warning { tools.status = nil }
        warning = nil
        micMeter = Meter()
        macMeter = Meter()
    }

    /// One of the three shape keys beside the camera key was pressed.
    func reshape(_ shape: Int) {
        self.shape = shape
        UserDefaults.standard.set(shape, forKey: Prefs.camShape)
        stage.reshape(shape)
    }

    /// Moves `strip` with the pointer in global screen coordinates without activating Notch.
    func dragStrip() {
        let mouse = NSEvent.mouseLocation
        if let offset = dragOffset {
            strip.setFrameOrigin(CGPoint(x: mouse.x - offset.x, y: mouse.y - offset.y))
        } else {
            dragOffset = CGPoint(x: mouse.x - strip.frame.minX, y: mouse.y - strip.frame.minY)
        }
    }

    func endDragStrip() { dragOffset = nil }

    /// The pause key: stops taking pictures and sound, or carries on. The file skips the pause, and so does the clock.
    func pause() {
        guard let started else { return }
        if let paused {
            self.started = started + Date().timeIntervalSince(paused)
            self.paused = nil
            if let recorder {
                recorder.resume()
                startMeter(recorder)
            }
        } else {
            paused = Date()
            recorder?.pause()
            stopMeter()
        }
        frame.paused = paused != nil
    }

    /// Takes everything off the screen and finishes the file. Returns nil if nothing was recorded.
    func end() async throws -> URL? {
        starting?.cancel()
        Sound.heldBack = tools.isRecording
        stopMeter()
        clicks.map(NSEvent.removeMonitor)
        clicks = nil
        frame.close()
        strip.orderOut(nil)
        strip.contentView = nil   // the strip's view holds on to this session; without this neither would ever be freed
        strip.close()
        stage.close()
        defer { if requestedAt != nil { (NSApp.delegate as? AppDelegate)?.dictation.updateMuting() } }
        return try await starting?.value?.stop()
    }
}
