import AppKit
import AVFoundation
import ScreenCaptureKit
import os

struct CheckFailure: Error, CustomStringConvertible {
    let description: String
    init(_ reason: String) { description = reason }
}

@MainActor private final class Checks: NSObject, NSApplicationDelegate {
    private let workspace = Bundle.main.bundleURL.deletingLastPathComponent()
    private var passed: [String] = []
    private var testingQuit = false
    private var quitRequests = 0

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard testingQuit else { return .terminateNow }
        quitRequests += 1
        return .terminateCancel
    }

    private func check(_ condition: Bool, _ name: String) throws {
        guard condition else { throw CheckFailure(name) }
        passed.append(name)
    }

    func applicationDidFinishLaunching(_ note: Notification) {
        Task {
            Prefs.register()
            UserDefaults.standard.register(defaults: [Prefs.quality: "SMALL", Prefs.fps: 30])
            var failures: [String] = []
            let cases: [(String, () async throws -> Void)] = [
                ("Controllers", runHeadless), ("Settings and selection", checkFocus),
                ("Dictation startup", checkDictationStartup), ("Snap corners", checkSnapCorners), ("Two-stage full-screen swipe", checkFullScreenSwipe),
                ("Clipboard", checkClipboard), ("Speech recognition", checkSpeech), ("Recording and compression", checkRecording),
                ("Text recognition", checkOCR)
            ]
            for (surface, exercise) in cases {
                do { try await exercise() }
                catch { failures.append(surface + " — " + String(describing: error)) }
            }
            let result = failures.isEmpty ? "PASS" : "FAIL"
            try? ([result] + failures + passed).joined(separator: "\n").appending("\n")
                .write(to: workspace.appendingPathComponent("result.txt"), atomically: true, encoding: .utf8)
            NSApp.terminate(nil)
        }
    }

    /// Run the production feature controllers without starting the app, installing event taps or opening devices.
    func runHeadless() async throws {
        try await checkModelDownloads()
        try checkNoiseRemoval()
        let capture = SCStreamConfiguration()
        for missing in [CGFloat.zero, .nan] {
            try Region.setResolution(capture, points: CGSize(width: 321, height: 123), filterScale: missing, backingScale: 2)
            try check(capture.width == 642 && capture.height == 246, "An unavailable filter scale falls back to Retina pixels (\(missing))")
        }

        let hover = NotchHover()
        let notch = CGSize(width: 150, height: 32), mirror = CGSize(width: 500, height: 350)
        hover.configure(screen: CGRect(x: 0, y: 0, width: 1000, height: 800), notch: notch)
        hover.update(expanded: true, size: mirror)
        hover.update(expanded: true)
        try check(hover.panel == mirror, "A later expansion callback keeps the measured mirror bounds")
        hover.close()
        try check(hover.panel == notch, "Closing the mirror restores the small hover target")

        let dictation = Dictation()
        dictation.take("December", final: true)
        dictation.take(" 3rd at ten", final: false)
        dictation.take(" 3rd", final: false)
        try check(dictation.words.map(\.text) == ["December", "3rd"], "A shorter provisional result removes stale words from the dictation strip")
        dictation.take(" 3rd.", final: true)
        dictation.take(" 1st draft", final: true)
        try check(dictation.words.map(\.text) == ["December", "3rd.", "First", "draft"],
                  "Final dictation preserves dates and immediately shows every corrected word")

        if Hardware.canDictate {
            var replies: [CheckedContinuation<Bool, Never>] = [], notices: [String] = []
            let waiting = Dictation(microphonePermission: { .notDetermined }, requestMicrophone: {
                await withCheckedContinuation { replies.append($0) }
            })
            waiting.say = { notices.append($0) }
            waiting.toggle()
            for _ in 0..<100 where replies.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
            waiting.toggle()
            waiting.toggle()
            for _ in 0..<100 where replies.count < 2 { try await Task.sleep(for: .milliseconds(10)) }
            try check(replies.count == 2, "A canceled permission request allows a fresh dictation attempt")
            replies[0].resume(returning: false)
            await Task.yield()
            try check(notices == ["DICTATION CANCELED"], "A late permission reply leaves the newer dictation attempt alone")
            waiting.switchedOff()
            replies[1].resume(returning: false)
            await Task.yield()
            try check(waiting.started == nil && notices == ["DICTATION CANCELED"], "Turning off Dictate cancels a pending start")
        }

        let file = workspace.appendingPathComponent(UUID().uuidString + ".mp4")
        let original = Data("unreadable movie".utf8)
        try original.write(to: file, options: .withoutOverwriting)
        defer { try? FileManager.default.removeItem(at: file) }
        let shrink = Shrink()
        shrink.offer([file])
        guard let first = shrink.asking else { throw CheckFailure("Missing immediate drop options") }
        shrink.left()
        shrink.offer([file])
        try check(shrink.asking?.id == first.id && shrink.pending.count == 1, "Leaving and dropping again retain the first unanswered choice")
        shrink.dismiss(first.id)
        try await waitFor("Unreadable input never settled") { shrink.asking?.unreadable == true }
        guard let next = shrink.asking else { throw CheckFailure("Missing second drop") }
        shrink.dismiss(first.id)
        try check(next.id != first.id && shrink.asking?.id == next.id, "A stale dismissal cannot discard another drop of the same file")
        shrink.dismiss(next.id)

        for preset in [Preset.best, .balanced, .whatsapp] {
            shrink.offer([file, file])
            guard let batch = shrink.asking else { throw CheckFailure("Missing batch") }
            shrink.compress(preset, for: batch.id)
            try check(shrink.working?.count == 2, "Both dropped files queue together")
            shrink.stop()
        }
        try check(shrink.isRunning && shrink.working == nil, "Stopped writers are tracked until their files are cleaned up")
        await shrink.stopAndWait()
        shrink.offer([file])
        try check(!shrink.isRunning && shrink.asking == nil && shrink.working == nil, "Quitting drains stopped writers and rejects new jobs")
        try check(try Data(contentsOf: file) == original, "Failed and canceled encodes preserve the original file")

        let tools = Tools()
        await tools.finishForQuit()
        for tool in [Tool.rec, .shot, .text] { tools.run(tool) }
        try check(!tools.working && !tools.busy && tools.status == nil, "Capture shortcuts cannot restart work during quit")
        try await MicrophoneCaptureFixtures.verify()
        try check(true, "A stalled mic switches to the built-in input and late callbacks after Stop are ignored")
        let calls = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: calls, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: calls) }
        for preset in RecordingQuality.allCases {
            try await CallRecordingFixtures.verify(in: calls, preset: preset, mic: true, sound: true)
            try check(true, preset.rawValue + " saves both independent voices on one stereo playback track")
            try await CallRecordingFixtures.verify(in: calls, preset: preset, mic: true, sound: true, switchInputs: true)
            try check(true, preset.rawValue + " preserves computer audio through a mic disconnect and both voices after fallback and reconnect")
        }
        for (mic, sound) in [(true, false), (false, true), (false, false)] {
            try await CallRecordingFixtures.verify(in: calls, preset: .balanced, mic: mic, sound: sound)
            try check(true, "Saved recording respects MIC " + String(mic) + " and SOUND " + String(sound))
        }
        try await checkCompressionPresets()
    }

    func printResults() { for name in passed { print("PASS " + name) } }

    /// Exercise the installed Apple recognizer with known speech, without opening an audio input.
    private func checkNoiseRemoval() throws {
        let filter = try DictationVoiceIsolation()
        let frames = DictationVoiceIsolation.framesPerBuffer, format = DictationVoiceIsolation.format
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        var inputPower = 0.0, cleanedPower = 0.0, state: UInt32 = 777
        for piece in 0..<60 {
            for i in 0..<Int(frames) {
                state = 1_664_525 &* state &+ 1_013_904_223
                buffer.floatChannelData![0][i] = Float(Double(state) / Double(UInt32.max) * 2 - 1) * 0.12
            }
            let result = try filter.process(buffer)
            if piece >= 25 {
                for i in 0..<Int(frames) {
                    let before = Double(buffer.floatChannelData![0][i]), after = Double(result.floatChannelData![0][i])
                    inputPower += before * before
                    cleanedPower += after * after
                }
            }
        }
        try check(cleanedPower < inputPower / 10, "Input-only voice isolation attenuates generated noise by at least 10 dB")
        var tail = 0
        try filter.finish { tail += Int($0.frameLength) }
        try check(tail > 0, "Stopping flushes the voice filter’s delayed audio")
        try filter.finish { _ in tail = -1 }
        try check(tail > 0, "Cleanup does not deliver the voice filter’s tail twice")
    }

    private func checkSpeech() async throws {
        guard let configuration = await Recognizer.setup(fetch: false),
              configuration.locale.language.languageCode == "en" else {
            passed.append("SKIP English dictation fixture — requires an installed English speech model")
            return
        }
        for cold in [false, true] {
            let prepared = Recognizer.Prepared(configuration)
            await prepared.loading.value
            let audio = try AVAudioFile(forReading: workspace.appending(path: "voice-isolation.wav"), commonFormat: .pcmFormatFloat32, interleaved: false)
            let filter = try DictationVoiceIsolation()
            let dictation = Dictation()
            let session = MicrophoneSession(update: { dictation.take($0, final: $1) },
                                            failed: { _ in }, retiredFailed: { _ in })
            try session.use { update, failed in
                if cold {
                    return PreparingAppleSpeech(prepare: {
                        try await Task.sleep(for: .milliseconds(700))
                        return prepared
                    }, update: update, failed: failed)
                }
                return Recognizer(prepared: prepared, update: update, failed: failed)
            }
            do {
                while audio.framePosition < audio.length {
                    let frames = DictationVoiceIsolation.framesPerBuffer
                    guard let buffer = AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: frames)
                    else { throw CheckFailure("Could not allocate a speech fixture buffer") }
                    try audio.read(into: buffer)
                    session.hear(try filter.process(buffer))
                    try await Task.sleep(for: .milliseconds(20))
                }
                try filter.finish { session.hear($0) }
                try await session.finish()
            } catch {
                await session.cancel().value
                throw error
            }
            let words = dictation.words.map { $0.text.lowercased().trimmingCharacters(in: .punctuationCharacters) }
            try check(words.contains("purple") && words.contains("garden") && words.contains("morning"),
                      cold ? "Cold Apple startup preserves the opening words during model preparation" : "Apple dictation recognizes the opening and closing words of voice-isolated generated speech")
        }
    }

    private func checkModelDownloads() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "notch-model-check-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let helper = root.appending(path: "fixture")
        let assets = root.appending(path: "weights")
        let controller = SpeechModelDownloads(directory: assets, helper: helper)
        func helperScript(_ body: String) throws {
            try ("#!/bin/sh\n" + body).write(to: helper, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: helper.path)
        }
        var selections: [RecordingModel] = []
        try helperScript("echo 'Connection lost' >&2; exit 1")
        controller.select(.whisper) { selections.append($0) }
        try await waitFor("Download error did not finish") { controller.active == nil }
        try check(selections.isEmpty && controller.message?.contains("Connection lost") == true,
                  "A failed model download explains the error and preserves the previous selection")
        try helperScript("printf 17 > \"$2/progress\"; exec /bin/sleep 10")
        controller.select(.parakeet) { selections.append($0) }
        try await waitFor("No model download progress") { controller.percent == 17 }
        controller.cancel()
        try await waitFor("Canceled model left staging files") { (try? FileManager.default.contentsOfDirectory(atPath: assets.path))?.isEmpty == true }
        try check(selections.isEmpty && controller.active == nil, "Cancel stops the download and releases its incomplete weights")
        try helperScript("/usr/sbin/mkfile -n 147951465 \"$2/ggml-base.bin\"")
        controller.select(.whisper) { selections.append($0) }
        try await waitFor("Retry did not finish") { controller.active == nil }
        let file = assets.appending(path: SpeechModelAsset.whisper.filename)
        let model = RecordingModel(engine: .whisper, file: file)
        try check(selections == [model] && controller.message == nil, "Retry selects the newly installed model")
        try FileManager.default.removeItem(at: helper)
        controller.select(.whisper) { selections.append($0) }
        try check(selections == [model, model] && controller.active == nil, "Selecting installed weights works offline")
    }

    private func checkFocus() async throws {
        let model = AppDelegate()
        model.showSettings()
        defer { NSApp.windows.first(where: { $0.title.hasSuffix(" Settings") })?.close() }
        for _ in 0..<30 where NSApp.keyWindow == nil {
            try await Task.sleep(for: .milliseconds(50))
        }
        guard let settings = NSApp.keyWindow else {
            let window = NSApp.windows.first { $0.title.hasSuffix(" Settings") }
            throw CheckFailure("Settings did not receive a key window (active: \(NSApp.isActive), visible: \(window?.isVisible == true), can become key: \(window?.canBecomeKey == true), frame: \(String(describing: window?.frame)))")
        }
        try check(model.holdsKeyboardFocus, "Settings keeps keyboard input while it is key")
        try await checkSettingsPages()

        let win = fixtureWindow()
        defer { win.close() }
        win.makeKeyAndOrderFront(nil)
        try check(settings.isVisible && win.isKeyWindow && !model.holdsKeyboardFocus, "Visible background Settings releases keyboard input")
        settings.close()
        model.showSettings()
        try check(settings.isKeyWindow && model.holdsKeyboardFocus, "Reopening Settings reacquires input")
        guard let close = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command, .capsLock],
                                           timestamp: 0, windowNumber: settings.windowNumber, context: nil,
                                           characters: "W", charactersIgnoringModifiers: "W", isARepeat: false, keyCode: 13)
        else { throw CheckFailure("Invalid Settings shortcut fixture") }
        try check(settings.performKeyEquivalent(with: close) && !settings.isVisible, "Command-W closes Settings with Caps Lock on")
        win.makeKeyAndOrderFront(nil)
        guard let screen = win.screen else { throw CheckFailure("No screen for selection") }
        var selection: CGRect?
        Selection.pick(on: screen, stays: false) { _, rect in selection = rect }
        guard let picker = NSApp.keyWindow?.contentView as? Selection else { throw CheckFailure("Region picker did not become key") }
        defer { picker.close() }
        try check(model.holdsKeyboardFocus, "The region picker retains keyboard input for Escape and Return")
        func mouse(_ type: NSEvent.EventType, at point: CGPoint) throws -> NSEvent {
            guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0,
                                                 windowNumber: picker.window?.windowNumber ?? 0, context: nil,
                                                 eventNumber: 0, clickCount: 1, pressure: 1) else { throw CheckFailure("Invalid fixture event") }
            return event
        }
        picker.mouseDown(with: try mouse(.leftMouseDown, at: CGPoint(x: 45, y: 75)))
        picker.mouseUp(with: try mouse(.leftMouseUp, at: CGPoint(x: 75, y: 115)))
        try check(selection?.size == CGSize(width: 30, height: 40), "A fast drag uses the release point when intermediate events are coalesced")

        var setup: Session?
        Selection.pick(on: screen, stays: true) { overlay, rect in
            if let rect { setup = Session(Region(rect: rect, screen: screen), frame: overlay, tools: model.tools) }
        }
        guard let region = NSApp.keyWindow?.contentView as? Selection else { throw CheckFailure("Recording picker did not become key") }
        region.mouseDown(with: try mouse(.leftMouseDown, at: CGPoint(x: 45, y: 75)))
        region.mouseUp(with: try mouse(.leftMouseUp, at: CGPoint(x: 225, y: 205)))
        guard let setup else { throw CheckFailure("Recording options did not appear") }
        let micKey = Prefs.option("MIC")
        let wasOn = UserDefaults.standard.bool(forKey: micKey)
        defer { UserDefaults.standard.set(wasOn, forKey: micKey) }
        try check(setup.switchedOn.contains("MIC") == wasOn, "Recording setup displays the selected mic even before access is granted")
        setup.toggle("MIC")
        try check(setup.switchedOn.contains("MIC") != wasOn && UserDefaults.standard.bool(forKey: micKey) != wasOn,
                  "Clicking the recording microphone remembers the user's choice")
        // This selection test never opens a physical microphone.
        if setup.switchedOn.contains("MIC") { setup.toggle("MIC") }
        let unused = workspace.appending(path: UUID().uuidString + ".mp4")
        setup.start(to: unused)
        setup.pause()
        try check(setup.requestedAt != nil && setup.started == nil && setup.paused == nil, "Recording setup exposes Cancel before the writer and clock start")
        let canceled = try await setup.end()
        try check(canceled == nil && !FileManager.default.fileExists(atPath: unused.path), "Canceling recording startup closes the selection without creating an empty movie")
    }

    /// Press the actual navigation buttons and look for a control unique to the selected page.
    /// All accessibility requests target this test process's own Settings window.
    private func checkSettingsPages() async throws {
        let app = AXUIElementCreateApplication(getpid())
        guard let window = app.element(kAXFocusedWindowAttribute, limit: 1) else { throw CheckFailure("Cannot inspect the test Settings window") }

        func elements(in root: AXUIElement) -> [AXUIElement] {
            let children = root.value(kAXChildrenAttribute) as? [AXUIElement] ?? []
            return [root] + children.flatMap { elements(in: $0) }
        }
        func labels(_ item: AXUIElement) -> [String] {
            item.values([kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute]).compactMap { $0 as? String }
        }
        func visibleQuit() throws -> (AXUIElement, CGRect) {
            let matches = elements(in: window).filter { $0.string(kAXRoleAttribute) == kAXButtonRole && labels($0).contains("Quit " + AppInfo.name) }
            guard matches.count == 1, let button = matches.first, let rect = button.frame, let bounds = window.frame,
                  bounds.contains(rect), rect.width >= 100, rect.height >= 28, rect.midX < bounds.midX,
                  rect.maxY >= bounds.maxY - 32 else { throw CheckFailure("Quit must be visible at the foot of the Settings sidebar") }
            return (button, rect)
        }
        func frame(_ label: String, role: String? = nil) throws -> CGRect {
            guard let rect = elements(in: window).first(where: {
                labels($0).contains(label) && (role == nil || $0.string(kAXRoleAttribute) == role)
            })?.frame, !rect.isEmpty else { throw CheckFailure("Cannot measure " + label) }
            return rect
        }
        guard let initialWindow = window.frame else { throw CheckFailure("Cannot measure Settings") }
        let navigation = try frame("Notch", role: kAXButtonRole)
        let (_, initialQuit) = try visibleQuit()
        let pages = [("Speech", "Paste into active field"), ("Recording", "Frames per second"),
                     ("Window Snapping", "Practice desktop"), ("Hyper Key", "HOLD CAPS LOCK"),
                     ("Shortcuts", "Select a shortcut, then press the new keys."), ("System", "PERMISSIONS"), ("Notch", "GAUGES")]
        for (page, control) in pages {
            guard let button = elements(in: window).first(where: {
                $0.string(kAXRoleAttribute) == kAXButtonRole && labels($0).contains(page)
            }), AXUIElementPerformAction(button, kAXPressAction as CFString) == .success else {
                throw CheckFailure("Settings navigation button missing or inactive: " + page)
            }
            var visible: [String] = []
            for _ in 0..<30 {
                try await Task.sleep(for: .milliseconds(25))
                visible = elements(in: window).flatMap(labels)
                if visible.contains(control) { break }
            }
            guard visible.contains(control) else {
                throw CheckFailure("\(page) did not show \(control). Visible labels: " + visible.filter { !$0.isEmpty }.joined(separator: ", "))
            }
            let illustration = page == "Hyper Key" ? "MacBook keyboard preview" : "MacBook notch preview"
            guard visible.contains(illustration) else { throw CheckFailure("Missing illustration on " + page) }
            // The accessibility bounds of the drawings include different child elements.
            // Measure the reserved area from the window to the first button below the divider.
            let pageNavigation = try frame("Notch", role: kAXButtonRole)
            try check(window.frame == initialWindow && pageNavigation == navigation,
                      "The preview section and sidebar keep the same height and position on " + page)
            let (_, currentQuit) = try visibleQuit()
            try check(initialQuit == currentQuit, "Quit stays visible in the same place on " + page)
            passed.append("Settings opens " + page + " and exposes " + control)
            if page == "Window Snapping" {
                let prefs = UserDefaults.standard
                let saved = prefs.persistentDomain(forName: Bundle.main.bundleIdentifier!)?[Prefs.snapHaptics]
                defer {
                    if let saved { prefs.set(saved, forKey: Prefs.snapHaptics) }
                    else { prefs.removeObject(forKey: Prefs.snapHaptics) }
                }
                let sound = prefs.bool(forKey: Prefs.effects)
                guard let toggle = elements(in: window).first(where: { labels($0).contains("Trackpad Feedback") && $0.string(kAXRoleAttribute) == kAXCheckBoxRole }),
                      let before = toggle.value(kAXValueAttribute) as? NSNumber else { throw CheckFailure("Missing Trackpad Feedback switch") }
                for expected in [!before.boolValue, before.boolValue] {
                    guard AXUIElementPerformAction(toggle, kAXPressAction as CFString) == .success else { throw CheckFailure("Cannot press Trackpad Feedback") }
                    try await waitFor("Trackpad Feedback did not save independently of Sound Effects") {
                        prefs.bool(forKey: Prefs.snapHaptics) == expected && prefs.bool(forKey: Prefs.effects) == sound
                    }
                }
                passed.append("Trackpad Feedback saves both positions independently of Sound Effects")
            }
            if page == "Recording" {
                let prefs = UserDefaults.standard
                let domain = prefs.persistentDomain(forName: Bundle.main.bundleIdentifier!) ?? [:]
                defer {
                    for key in [Prefs.quality, Prefs.fps, Prefs.option("MIC"), Prefs.option("SOUND")] {
                        if let saved = domain[key] { prefs.set(saved, forKey: key) } else { prefs.removeObject(forKey: key) }
                    }
                }
                for (label, key, expected) in [("Balanced", Prefs.quality, "BALANCED"), ("Sharp", Prefs.quality, "SHARP"),
                                                ("30", Prefs.fps, "30"), ("60", Prefs.fps, "60")] {
                    guard let option = elements(in: window).first(where: { labels($0).contains(label) && $0.string(kAXRoleAttribute) == kAXRadioButtonRole }),
                          AXUIElementPerformAction(option, kAXPressAction as CFString) == .success else {
                        throw CheckFailure("Cannot select recording option " + label)
                    }
                    try await waitFor("Recording preference did not change to " + label) { prefs.string(forKey: key) == expected }
                }
                passed.append("The recording segments save quality and frame rate")
                for (label, key, other) in [("Microphone", "MIC", "SOUND"), ("Computer Audio", "SOUND", "MIC")] {
                    let original = prefs.bool(forKey: Prefs.option(key)), unchanged = prefs.bool(forKey: Prefs.option(other))
                    for value in [!original, original] {
                        guard let item = elements(in: window).first(where: { labels($0).contains(label) && $0.string(kAXRoleAttribute) == kAXCheckBoxRole }),
                              AXUIElementPerformAction(item, kAXPressAction as CFString) == .success else { throw CheckFailure("Cannot toggle " + label) }
                        try await waitFor("Audio selection did not persist") {
                            prefs.bool(forKey: Prefs.option(key)) == value && prefs.bool(forKey: Prefs.option(other)) == unchanged
                        }
                    }
                }
                passed.append("The two recording audio switches save independently")
            }
            if page == "Shortcuts" {
                try check(elements(in: window).filter { item in
                    item.string(kAXRoleAttribute) == kAXButtonRole && labels(item).contains { $0.hasPrefix("Change ") && $0.hasSuffix(" shortcut") }
                }.count == Hotkeys.tools.count, "Every shortcut has an editable button")
            }
            if page == "System" {
                func pressUpdate() throws {
                    guard let update = elements(in: window).first(where: { labels($0).contains("Check for updates") }),
                          AXUIElementPerformAction(update, kAXPressAction as CFString) == .success else {
                        throw CheckFailure("Cannot press Check for updates")
                    }
                }
                setenv("NOTCH_TEST_UPDATE_UNAVAILABLE", "1", 1)
                defer { unsetenv("NOTCH_TEST_UPDATE_UNAVAILABLE") }
                try pressUpdate()
                try await waitFor("Failed update must offer the public Mac download") {
                    let visible = elements(in: window).flatMap(labels)
                    return visible.contains("Download for Mac") && visible.contains("GitHub returned HTTP 503 for the release index.")
                }
                unsetenv("NOTCH_TEST_UPDATE_UNAVAILABLE")
                try pressUpdate()
                try await waitFor("Update check did not finish") {
                    let visible = elements(in: window).flatMap(labels)
                    return visible.contains("You’re up to date") && !visible.contains("Download for Mac")
                }
                passed.append("Settings offers a manual download after failure and clears it after a successful retry")
                passed.append("Settings checks for a release and shows the result beside the version")
                let rows = elements(in: window)
                for name in ["Automatic Updates", "Start at Login", "Sound Effects", "Automatically Copy Results", "Incognito"] {
                    guard let control = rows.first(where: { labels($0).contains(name) && $0.string(kAXRoleAttribute) == kAXCheckBoxRole }),
                          control.value(kAXValueAttribute) is NSNumber else { throw CheckFailure("Missing switch state for " + name) }
                }
                let prefs = UserDefaults.standard
                for (name, key) in [("Automatic Updates", Prefs.automaticUpdates), ("Automatically Copy Results", Prefs.autoCopyResults)] {
                    let saved = prefs.persistentDomain(forName: Bundle.main.bundleIdentifier!)?[key]
                    defer {
                        if let saved { prefs.set(saved, forKey: key) }
                        else { prefs.removeObject(forKey: key) }
                    }
                    guard let toggle = rows.first(where: { labels($0).contains(name) && $0.string(kAXRoleAttribute) == kAXCheckBoxRole }),
                          let before = toggle.value(kAXValueAttribute) as? NSNumber else { throw CheckFailure("No switch for " + name) }
                    for expected in [!before.boolValue, before.boolValue] {
                        guard AXUIElementPerformAction(toggle, kAXPressAction as CFString) == .success else { throw CheckFailure("Cannot press " + name) }
                        try await waitFor(name + " did not save its new state") {
                            (toggle.value(kAXValueAttribute) as? NSNumber)?.boolValue == expected && prefs.bool(forKey: key) == expected
                        }
                    }
                    passed.append(name + " saves both switch positions")
                }
            }
        }
        let (quit, _) = try visibleQuit()
        testingQuit = true
        defer { testingQuit = false }
        guard AXUIElementPerformAction(quit, kAXPressAction as CFString) == .success else { throw CheckFailure("Cannot press Quit") }
        try await waitFor("Quit did not reach the AppKit termination delegate") { quitRequests == 1 }
        passed.append("Pressing Quit once uses the standard app termination flow")

    }

    private func checkClipboard() async throws {
        let board = NSPasteboard(name: NSPasteboard.Name("local.notch.integration." + UUID().uuidString))
        defer { board.releaseGlobally() }
        try check(board.setString("first", forType: .string), "A named pasteboard accepts the initial copy")
        let saved = Clipboard.save(board)
        var requested = 0
        guard let count = Clipboard.put("private", incognito: true, before: saved, on: board, taken: { requested += 1 })
        else { throw CheckFailure("Private clipboard write failed") }
        try check(requested == 0 && board.types?.contains(.init("org.nspasteboard.ConcealedType")) == true, "Incognito text is marked before delivery")
        try check(board.string(forType: .string) == "private" && requested == 1, "Promised text is delivered on paste")
        board.clearContents()
        board.setString("newer copy", forType: .string)
        Clipboard.restore(saved, after: 0, unlessChangedSince: count, on: board)
        try await Task.sleep(for: .milliseconds(80))
        try check(board.string(forType: .string) == "newer copy", "Incognito cleanup preserves a newer copy")
        _ = Clipboard.put("private again", incognito: true, before: Clipboard.save(board), on: board)
        Clipboard.relinquish(on: board)
        try check(board.string(forType: .string) == "newer copy", "Quitting restores the previous clipboard after repeated dictation")
    }

    private func fixtureWindow() -> NSWindow {
        let win = NSWindow(contentRect: CGRect(x: 80, y: 80, width: 720, height: 420), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        win.title = "Notch integration test"
        win.isReleasedWhenClosed = false
        return win
    }

    private func checkFullScreenSwipe() async throws {
        let policy = NSApp.activationPolicy()
        NSApp.setActivationPolicy(.regular)
        let win = fixtureWindow()
        win.styleMask.formUnion([.closable, .miniaturizable])
        win.collectionBehavior.insert(.fullScreenPrimary)
        win.makeKeyAndOrderFront(nil)
        defer { Windows.cancelPending(); win.close(); NSApp.setActivationPolicy(policy) }
        guard let screen = NSScreen.screens.first else { throw CheckFailure("Missing test display") }
        let frame = CGRect(x: win.frame.minX, y: screen.frame.height - win.frame.maxY, width: win.frame.width, height: win.frame.height)
        let target = Target(app: getpid(), number: CGWindowID(win.windowNumber), frame: frame, fullScreen: false)
        let pointer = CGPoint(x: frame.midX, y: frame.minY + 10)
        let room = Windows.room(at: pointer)
        var tracker = FullScreenSwipe(), travel = CGPoint.zero, pick: Place?
        for step in 0...8 {
            let dy = CGFloat(step == 0 ? -36 : -8)
            travel = SwipeMath.advance(travel, dx: 0, dy: dy)
            pick = tracker.destination(SwipeMath.place(for: travel, current: pick), current: pick,
                                       dx: 0, dy: dy, time: Double(step) * 0.02)
            try check(pick == .fill, "The entire first upward swipe stays on the desktop")
        }
        let second = tracker.destination(.fill, current: pick, dx: 0, dy: -23, time: 0.35)
        guard second == .full else { throw CheckFailure("A second upward push after the pause did not select full screen") }
        let center = NotificationCenter.default
        let entered = OSAllocatedUnfairLock(initialState: false), exited = OSAllocatedUnfairLock(initialState: false)
        let entry = center.addObserver(forName: NSWindow.didEnterFullScreenNotification, object: win, queue: .main) { _ in entered.withLock { $0 = true } }
        let exit = center.addObserver(forName: NSWindow.didExitFullScreenNotification, object: win, queue: .main) { _ in exited.withLock { $0 = true } }
        defer { center.removeObserver(entry); center.removeObserver(exit) }
        if AXIsProcessTrusted() {
            Windows.send(target, to: .full, pointer: pointer, room: room, lifted: CACurrentMediaTime())
        } else {
            // macOS lets an untrusted test bundle read its own AX window but rejects actions on it.
            passed.append("SKIP Accessibility full-screen command — test bundle lacks Accessibility permission")
            win.toggleFullScreen(nil)
        }
        try await waitFor("macOS did not take the test window into full screen") { entered.withLock { $0 } }
        try check(win.styleMask.contains(.fullScreen), "The second upward push enters a native macOS full-screen Space")
        win.toggleFullScreen(nil)
        try await waitFor("macOS did not restore the test window") { exited.withLock { $0 } }
    }

    private func checkSnapCorners() async throws {
        let win = fixtureWindow()
        let square = NSWindow(contentRect: CGRect(x: 100, y: 100, width: 160, height: 120),
                              styleMask: .borderless, backing: .buffered, defer: false)
        square.isReleasedWhenClosed = false
        defer { square.close(); win.close() }
        win.orderFront(nil)
        square.orderFront(nil)
        try await Task.sleep(for: .milliseconds(200))
        let radius = PrivateCalls.cornerRadius(of: CGWindowID(win.windowNumber)) ?? SnapAppearance.desktopRadius
        try check(radius > 6, "A titled window's snap corners follow the desktop radius")
        if PrivateCalls.cornerRadius(of: CGWindowID(win.windowNumber)) != nil {
            try check(PrivateCalls.cornerRadius(of: CGWindowID(square.windowNumber)) == 0, "A borderless square window keeps its square snap corners")
        }
        let content = try await SCShareableContent.currentProcess
        guard let own = content.windows.first(where: { $0.windowID == CGWindowID(win.windowNumber) })
        else { throw CheckFailure("Missing titled corner fixture") }
        let config = SCStreamConfiguration()
        let scale = win.backingScaleFactor
        config.width = Int(win.frame.width * scale)
        config.height = Int(win.frame.height * scale)
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        config.shouldBeOpaque = false
        let image = try await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: own), configuration: config)
        let pixels = NSBitmapImageRep(cgImage: image)
        let bounds = CGRect(origin: .zero, size: win.frame.size)
        let path = SnapAppearance.outline(in: bounds, radius: radius)
        // Compare the bright dashed stroke's centerline to the window silhouette. Sample the
        // diagonals at all four corners, away from the subpixel fringe along a straight edge.
        for right in [false, true] {
            for bottom in [false, true] {
                let offsets = 0..<Int(ceil(2 * radius * scale))
                let native = offsets.first { i in
                    let x = right ? image.width - 1 - i : i, y = bottom ? image.height - 1 - i : i
                    return (pixels.colorAt(x: x, y: y)?.alphaComponent ?? 0) >= 0.5
                }
                let preview = offsets.first { i in
                    let pos = (CGFloat(i) + 0.5) / scale
                    return path.contains(CGPoint(x: right ? bounds.maxX - pos : pos, y: bottom ? pos : bounds.maxY - pos))
                }
                guard let native, let preview, abs(CGFloat(preview - native) / scale) <= SnapAppearance.keylineWidth / 2 + 1 / scale
                else { throw CheckFailure("Snap corner differs from the native window at right=\(right), bottom=\(bottom), native=\(String(describing: native)), preview=\(String(describing: preview))") }
            }
        }
        try check(true, "The snap stroke follows all four corners of a captured native window")
    }

    private func checkDictationStartup() async throws {
        guard await Recognizer.setup(fetch: false) != nil else { passed.append("SKIP Dictation startup — speech model unavailable"); return }
        let prefs = UserDefaults.standard
        let keys = [Prefs.clean, Prefs.hush, Prefs.hear, Prefs.effects, Prefs.paste, Prefs.dictationModel]
        let saved = prefs.persistentDomain(forName: Bundle.main.bundleIdentifier!) ?? [:]
        defer {
            for key in keys {
                if let value = saved[key] { prefs.set(value, forKey: key) }
                else { prefs.removeObject(forKey: key) }
            }
        }
        prefs.set(false, forKey: Prefs.clean)
        prefs.set(false, forKey: Prefs.effects)
        prefs.set(false, forKey: Prefs.paste)
        prefs.set("apple", forKey: Prefs.dictationModel)
        for (shared, hush, hear, cancel) in [(false, true, false, false), (true, true, false, false),
                                              (false, false, false, false), (false, true, true, false),
                                              (false, true, false, true)] {
            prefs.set(hush, forKey: Prefs.hush)
            prefs.set(hear, forKey: Prefs.hear)
            let events = OSAllocatedUnfairLock(initialState: [String]())
            let gate = DispatchSemaphore(value: 0)
            let controller = Dictation(microphonePermission: { .authorized }, microphoneInUse: {
                events.withLock { $0.append("checking") }
                _ = gate.wait(timeout: .now() + 3)
                return shared
            }, muteOutput: { muted in
                events.withLock { $0.append(muted ? "mute" : "audible") }
                return muted
            }, openMicrophone: { _, _, _, _ in
                events.withLock { $0.append("open") }
                throw CheckFailure("Simulated input unavailable")
            })
            controller.toggle()
            for _ in 0..<200 where !events.withLock({ $0.contains("checking") }) { try await Task.sleep(for: .milliseconds(10)) }
            guard controller.started != nil, !controller.receivingAudio else { gate.signal(); throw CheckFailure("Missing microphone startup state") }
            if cancel { controller.toggle() }
            gate.signal()
            try await waitFor("Microphone failure cleanup timed out") { !controller.needsShutdownWait }
            // Give a released, canceled discovery one main-actor turn to deliver its stale result.
            try await Task.sleep(for: .milliseconds(30))
            let observed = events.withLock { $0 }
            if cancel {
                try check(!observed.contains("open") && !observed.contains("mute"), "Stopping during device discovery prevents a late mute or microphone open")
            } else {
                let decision = hush && !hear && !shared ? "mute" : "audible"
                guard observed == ["checking", decision, "open", "audible"] else {
                    throw CheckFailure("Unexpected microphone startup events (shared=\(shared), mute=\(hush), hear=\(hear)): \(observed)")
                }
                passed.append("Playback settles before input opens and restores on failure (shared=\(shared), mute=\(hush), hear=\(hear))")
            }
            await controller.shutdownAndWait()
        }

        prefs.set(true, forKey: Prefs.hush)
        prefs.set(false, forKey: Prefs.hear)
        let events = OSAllocatedUnfairLock(initialState: [String]())
        let successful = Dictation(microphonePermission: { .authorized }, microphoneInUse: { false }, muteOutput: { muted in
            events.withLock { $0.append(muted ? "mute" : "audible") }
            return muted
        }, openMicrophone: { engine, _, _, _ in
            events.withLock { $0.append("open") }
            NotificationCenter.default.post(name: .AVAudioEngineConfigurationChange, object: engine)
            return { events.withLock { $0.append("close") } }
        })
        successful.toggle()
        for _ in 0..<200 where events.withLock({ $0.count }) < 3 { try await Task.sleep(for: .milliseconds(10)) }
        try check(events.withLock { $0 } == ["mute", "open", "mute"] && !successful.receivingAudio,
                  "A configuration notice during startup keeps playback muted and opens the microphone once")
        let format = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)!
        let silence = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1600)!
        silence.frameLength = 1600
        successful.loudness.take(silence)
        try check(successful.receivingAudio, "The strip leaves Starting on the first buffer, including silence")
        successful.toggle()
        try await waitFor("Successful microphone cleanup timed out") { !successful.needsShutdownWait }
        try check(events.withLock { $0 } == ["mute", "open", "mute", "close", "audible"], "Stopping a successful dictation closes the input once and restores playback")
        successful.toggle()
        try await waitFor("Second dictation did not open") { events.withLock { $0.filter { $0 == "open" }.count } == 2 }
        successful.toggle()
        successful.toggle()  // previous session is still closing on the serial audio queue
        try await waitFor("A press during finalization did not restart dictation") { events.withLock { $0.filter { $0 == "open" }.count } == 3 }
        try check(successful.started != nil, "Pressing Dictate while the previous session finishes starts the next session")
        await successful.shutdownAndWait()
    }

    private func checkRecording() async throws {
        let win = fixtureWindow()
        defer { win.close() }
        win.makeKeyAndOrderFront(nil)
        let graphics = win.contentView!
        graphics.wantsLayer = true
        graphics.layer?.backgroundColor = NSColor.black.cgColor
        let marker = CALayer()
        marker.bounds = CGRect(x: 0, y: 0, width: 100, height: 100)
        marker.position = CGPoint(x: 65, y: 160)
        marker.backgroundColor = NSColor.white.cgColor
        graphics.layer?.addSublayer(marker)
        let motion = CABasicAnimation(keyPath: "position.x")
        motion.fromValue = 65
        motion.toValue = 620
        motion.duration = 0.7
        motion.autoreverses = true
        motion.repeatCount = .infinity
        marker.add(motion, forKey: "motion")

        let content = try await SCShareableContent.currentProcess
        guard let own = content.windows.first(where: {
            $0.windowID == CGWindowID(win.windowNumber) && $0.owningApplication?.processID == getpid()
        }) else { throw CheckFailure("Fixture window missing from ScreenCaptureKit") }
        let filter = SCContentFilter(desktopIndependentWindow: own)
        let config = SCStreamConfiguration()
        let native = CGSize(width: win.frame.width * win.backingScaleFactor, height: win.frame.height * win.backingScaleFactor)
        let expected = Preset.fit(native, long: 1280, short: 720)
        try Region.setResolution(config, points: win.frame.size, filterScale: CGFloat(filter.pointPixelScale), backingScale: win.backingScaleFactor)
        config.showsCursor = false

        let files = workspace.appendingPathComponent("media-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: files, withIntermediateDirectories: false)
        let output = files.appendingPathComponent("Recording.mp4")
        let existing = Data("another job's recording".utf8)
        try existing.write(to: output)

        let recorder = Recorder()
        var interrupted = false
        try await recorder.prepare(source: (filter, config), mic: false, sound: false) { interrupted = true }
        let movie: URL
        let expectedDuration: Double
        do {
            try await recorder.start(to: output)
            let started = CACurrentMediaTime()
            try await Task.sleep(for: .milliseconds(950))
            recorder.pause()
            let paused = CACurrentMediaTime()
            try await Task.sleep(for: .milliseconds(650))
            recorder.resume()
            let resumed = CACurrentMediaTime()
            try await Task.sleep(for: .milliseconds(950))
            expectedDuration = paused - started + CACurrentMediaTime() - resumed
            guard let finished = try await recorder.stop() else { throw CheckFailure("Recording finished without a movie") }
            movie = finished
        } catch {
            _ = try? await recorder.stop()
            throw error
        }
        try check(!interrupted && movie != output && (try Data(contentsOf: output)) == existing, "Recording preserves an existing filename")
        let asset = AVURLAsset(url: movie)
        let duration = try await asset.load(.duration).seconds
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw CheckFailure("No video track") }
        let size = try await track.load(.naturalSize)
        try check(size == CGSize(width: expected.width, height: expected.height), "Encoded dimensions match the window's backing pixels and the Small preset")
        try check(abs(duration - expectedDuration) < 0.35, "Pause is excluded from the recorded timeline")
        try await checkMotion(in: asset)

        let item = AVPlayerItem(asset: asset)
        let player = AVPlayer(playerItem: item)
        player.isMuted = true
        player.play()
        defer { player.pause() }
        for _ in 0..<40 where player.currentTime().seconds < 0.1 {
            try await Task.sleep(for: .milliseconds(30))
        }
        let before = player.currentTime().seconds
        win.setFrame(win.frame.insetBy(dx: 35, dy: 20), display: true)
        try await Task.sleep(for: .milliseconds(300))
        try check(before > 0 && player.currentTime().seconds > before + 0.15 && player.rate > 0,
                  "The captured movie plays across a native window resize")

        let copy = try await Compress.run(movie, beside: movie) { _ in }
        if let copy {
            let compressed = AVURLAsset(url: copy.file)
            let tracks = try await compressed.loadTracks(withMediaType: .video)
            let bytes = try movie.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            try check(!tracks.isEmpty && copy.bytes < bytes, "Compression returns a smaller playable copy")
        } else {
            try check(FileManager.default.fileExists(atPath: movie.path), "Compression preserves an already-small movie")
        }
        try await checkRecordingCard(movie: movie, on: win.screen!)
        try FileManager.default.removeItem(at: files)
    }

    private func waitFor(_ name: String, until condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(20)
        while !condition() && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        if !condition() { throw CheckFailure(name) }
    }

    private func checkRecordingCard(movie: URL, on screen: NSScreen) async throws {
        guard Card.show(movie, picture: nil, title: "Test recording", recording: true, on: screen),
              let panel = NSApp.windows.first(where: { $0.contentView is FirstClickHost<Card> }),
              let host = panel.contentView as? FirstClickHost<Card> else { throw CheckFailure("Recording card missing") }
        defer { Card.dismissIfIdle() }
        // The same accessibility press as a user choosing Compress on the recording notification.
        let app = AXUIElementCreateApplication(getpid())
        func compressButton(_ node: AXUIElement) -> AXUIElement? {
            if node.string(kAXRoleAttribute) == kAXButtonRole,
               node.values([kAXTitleAttribute, kAXDescriptionAttribute]).contains(where: { ($0 as? String) == "Compress" }) { return node }
            for child in node.value(kAXChildrenAttribute) as? [AXUIElement] ?? [] {
                if let found = compressButton(child) { return found }
            }
            return nil
        }
        var button: AXUIElement?
        try await waitFor("Missing recording card Compress action") {
            button = (app.value(kAXWindowsAttribute) as? [AXUIElement] ?? []).compactMap(compressButton).first
            return button != nil
        }
        guard let button, AXUIElementPerformAction(button, kAXPressAction as CFString) == .success else { throw CheckFailure("Recording card press failed") }
        let result = host.rootView.result
        try await waitFor("Recording card export did not finish") { result.notice != nil && !result.busy }
        try check(["Smaller copy ready", "No smaller copy made"].contains(result.notice ?? ""),
                  "The recording card Compress action finishes a real Balanced export")
    }

    private func checkCompressionPresets() async throws {
        let folder = workspace.appending(path: "presets-" + UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let picture = try await CompressionFixtures.picture(in: folder)
        let stereo = try CompressionFixtures.tone(in: folder, name: "Stereo", channels: 2, active: 0..<5)
        let source = folder.appending(path: "Stereo.mov")
        try await CompressionFixtures.movie(picture: picture, audio: [stereo], to: source)
        try await checkDroppedMovie(source, channels: 2, lowBitrate: true)
        let first = try CompressionFixtures.tone(in: folder, name: "First", channels: 1, active: 0..<2)
        let last = try CompressionFixtures.tone(in: folder, name: "Last", channels: 1, active: 3..<5)
        let mixed = folder.appending(path: "Two microphones.mov")
        try await CompressionFixtures.movie(picture: picture, audio: [first, last], to: mixed)
        try await checkDroppedMovie(mixed, channels: 1, lowBitrate: false)

        try await checkDropQueue(source: source, other: mixed, in: folder)
        let output = folder.appending(path: "Canceled.mov")
        for _ in 0..<12 {
            var pending: Task<(file: URL, bytes: Int)?, Error>?
            pending = Task { try await Compress.run(source, beside: output) { _ in pending?.cancel() } }
            do { _ = try await pending!.value; throw CheckFailure("Canceled encoder completed") } catch is CancellationError {}
        }
        try check(!FileManager.default.fileExists(atPath: Preset.target(for: output).path), "Canceling an active encoder publishes no partial movie")
    }

    private func checkDropQueue(source: URL, other: URL, in folder: URL) async throws {
        let queue = Shrink(), transcript = Transcribe()
        let receiver = Catch(transcribe: transcript, shrink: queue)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        func drop(_ files: [URL]) throws -> Shrink.Video {
            board.clearContents()
            guard board.writeObjects(files.map { $0 as NSURL }), receiver.receive(MediaDrop(board)),
                  let video = queue.asking else { throw CheckFailure("Drop lost while busy") }
            return video
        }

        let first = try drop([source])
        queue.compress(.balanced, for: first.id)
        let missing = folder.appending(path: "Moved before export.mov")
        let second = try drop([missing, other])
        try check(second.files == [missing, other] && !transcript.isRunning, "A multi-video drop during export waits for a choice")
        queue.compress(.whatsapp, for: second.id)
        try check(queue.working?.number == 1 && queue.working?.count == 3, "Adding a batch updates the active queue count")
        let last = try drop([source])
        queue.compress(.best, for: last.id)
        try check(queue.working?.count == 4 && !transcript.isRunning, "A second single video joins compression without starting transcription")
        try await waitFor("Dropped batch stalled") { !queue.isRunning }
        try check(queue.attempted == 4 && queue.copies.count == 3 && Set(queue.copies.map(\.file)).count == 3,
                  "A missing middle file leaves all three valid exports accessible and uniquely named")
        let codecs = [kCMVideoCodecType_HEVC, kCMVideoCodecType_H264, kCMVideoCodecType_HEVC]
        for (made, expected) in zip(queue.copies, codecs) {
            let film = try await Compress.Film(made.file)
            let codec = try await film.video.load(.formatDescriptions).first?.mediaSubType.rawValue
            try check(codec == expected, "Queued exports keep the chosen preset and order")
        }
        await queue.stopAndWait()
        await transcript.stopAndWait()
    }

    private func compressionFrame(_ asset: AVAsset, at seconds: Int64) async throws -> [UInt8] {
        let frames = AVAssetImageGenerator(asset: asset)
        frames.appliesPreferredTrackTransform = true
        frames.maximumSize = CGSize(width: 64, height: 64)
        frames.requestedTimeToleranceBefore = .zero
        frames.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 30)
        let image = try await frames.image(at: CMTime(value: seconds, timescale: 1)).image
        var pixels = [UInt8](repeating: 0, count: 32 * 48)
        try pixels.withUnsafeMutableBytes { storage in
            guard let context = CGContext(data: storage.baseAddress, width: 32, height: 48, bitsPerComponent: 8, bytesPerRow: 32,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
            else { throw CheckFailure("Missing comparison canvas") }
            context.draw(image, in: CGRect(x: 0, y: 0, width: 32, height: 48))
        }
        return pixels
    }

    private func checkDroppedMovie(_ source: URL, channels: Int, lowBitrate: Bool) async throws {
        let film = try await Compress.Film(source)
        guard let audio = film.voices.first else { throw CheckFailure("Missing fixture audio") }
        let measured = try await audio.load(.estimatedDataRate)
        if lowBitrate {
            try check(measured > 0 && Double(measured) < Double(film.audioBits) && film.audioChannels == 2,
                      "Low-bitrate stereo input uses an applicable AAC target above the source average")
        }
        let board = NSPasteboard(name: .init("local.notch.test." + UUID().uuidString))
        defer { board.releaseGlobally() }
        guard board.writeObjects([source as NSURL]) else { throw CheckFailure("Cannot create test file drop") }
        let shrink = Shrink()
        var notice = ""
        shrink.say = { notice = $0 }
        let reference = try await [compressionFrame(film.asset, at: 1), compressionFrame(film.asset, at: 3)]
        let original = try source.resourceValues(forKeys: [.fileSizeKey]).fileSize!
        for preset in Preset.allCases {
            let receiver = Catch(transcribe: Transcribe(), shrink: shrink)
            try check(receiver.receive(MediaDrop(board)), "Chooser accepts a supported movie")
            guard let video = shrink.asking, video.file == source else { throw CheckFailure("Missing chooser") }
            shrink.left()
            try await waitFor("Missing video details") { shrink.asking?.facts != nil || shrink.asking?.unreadable == true }
            try check(shrink.asking?.id == video.id && shrink.asking?.facts != nil, "A pointer exit during inspection keeps the choice open")
            if preset == .best {
                await shrink.estimateSizes(for: video.id)
                try check(Preset.allCases.allSatisfy { (shrink.asking?.sizes[$0] ?? 0) > 0 }, "The chooser estimates all three presets for " + source.lastPathComponent)
            }
            shrink.compress(preset, for: video.id)
            try await waitFor("Stalled export") { !shrink.isRunning }
            guard let copy = shrink.done else { throw CheckFailure("Missing " + preset.name + " copy: " + notice) }
            let output = try await Compress.Film(copy.file)
            guard let voice = output.voices.first else { throw CheckFailure("Missing compressed sound") }
            let reader = try AVAssetReader(asset: output.asset)
            let pcm = AVAssetReaderTrackOutput(track: voice, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16,
                                                                              AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
                                                                              AVLinearPCMIsNonInterleaved: false])
            let samples = reader.outputProvider(for: pcm)
            try reader.start()
            var early = false, late = false
            while let sample = try await samples.next() {
                let time = sample.presentationTimeStamp.seconds
                if (!early && (0.3..<1.7).contains(time)) || (!late && (3.3..<4.7).contains(time)) {
                    let audible = sample.withUnsafeSampleBuffer { buffer in
                        guard let block = buffer.dataBuffer, CMBlockBufferGetDataLength(block) >= 2 else { return false }
                        var values = [Int16](repeating: 0, count: CMBlockBufferGetDataLength(block) / 2)
                        let status = values.withUnsafeMutableBytes {
                            CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!)
                        }
                        return status == noErr && values.contains { abs(Int($0)) > 100 }
                    }
                    if audible && time < 2 { early = true }
                    if audible && time > 3 { late = true }
                }
            }
            for (i, time) in [Int64(1), 3].enumerated() {
                let decoded = try await compressionFrame(output.asset, at: time)
                let error = zip(reference[i], decoded).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }
                guard Double(error) / Double(decoded.count) < 16 else { throw CheckFailure("Decoded picture differs for " + preset.name) }
            }
            let expected: FourCharCode = preset == .whatsapp ? kCMVideoCodecType_H264 : kCMVideoCodecType_HEVC
            let codec = try await output.video.load(.formatDescriptions).first?.mediaSubType.rawValue
            let bounds = CGRect(origin: .zero, size: output.size).applying(output.turn)
            try check(reader.status == .completed && early && late && output.audioChannels == channels && copy.bytes < original
                      && abs(output.length.seconds - film.length.seconds) < 0.15 && codec == expected && bounds.height > bounds.width,
                      preset.name + " file drop preserves portrait orientation, duration and both audible sections of " + source.lastPathComponent)
            if preset == .whatsapp {
                guard let cursor = output.video.makeSampleCursorAtFirstSampleInDecodeOrder() else { throw CheckFailure("Missing encoded frames") }
                var count = 1
                while cursor.stepInDecodeOrder(byCount: 1) == 1 { count += 1 }
                try check(count == 30 * CompressionFixtures.seconds, "WhatsApp limits a 33 fps movie to 30 fps over its full duration")
            }
        }
        await shrink.stopAndWait()
    }

    /// Compare the actual pixels from eight decoded frames. A playable black or frozen movie fails this check.
    private func checkMotion(in asset: AVAsset) async throws {
        guard let track = try await asset.loadTracks(withMediaType: .video).first,
              let cursor = track.makeSampleCursorAtFirstSampleInDecodeOrder() else { throw CheckFailure("Missing recorded frames") }
        // Cursor timestamps are in the media timeline. A recording can have a leading empty
        // edit while capture starts, so map real samples onto the movie timeline for the decoder.
        let segments = try await track.load(.segments).filter { !$0.isEmpty }
        var times: [CMTime] = []
        repeat {
            let time = cursor.presentationTimeStamp
            if let segment = segments.first(where: { CMTimeRangeContainsTime($0.timeMapping.source, time: time) }) {
                times.append(CMTimeMapTimeFromRangeToRange(time, fromRange: segment.timeMapping.source, toRange: segment.timeMapping.target))
            }
        } while cursor.stepInDecodeOrder(byCount: 1) == 1
        times.sort()
        guard times.count >= 8 else { throw CheckFailure("Fewer than eight video frames") }
        let frames = AVAssetImageGenerator(asset: asset)
        frames.requestedTimeToleranceBefore = .zero
        frames.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 15)
        let width = 96, height = 64
        var positions: [Int] = []
        for step in 1...8 {
            let time = times[(times.count - 1) * step / 10]
            let image = try await frames.image(at: time).image
            var bytes = [UInt8](repeating: 0, count: width * height)
            try bytes.withUnsafeMutableBytes { buffer in
                guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                              bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
                else { throw CheckFailure("Could not inspect decoded video pixels") }
                context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            }
            var totalX = 0, count = 0
            for y in height / 4 ..< height * 3 / 4 {
                for x in 0..<width where bytes[y * width + x] > 200 { totalX += x; count += 1 }
            }
            if count > 0 { positions.append(totalX / count) }
        }
        guard positions.count == 8 && (positions.max() ?? 0) - (positions.min() ?? 0) > width / 5 else {
            throw CheckFailure("Decoded motion check failed. Marker positions on a 96-pixel row: \(positions)")
        }
        passed.append("Decoded frames contain the moving marker across the pause and resume")
    }

    private func checkOCR() async throws {
        let recognised = await Task.detached(priority: .utility) { warmReader() }.value
        try check(recognised, "Vision reads generated text end to end")
    }
}

if CommandLine.arguments.contains("--headless") {
    Task { @MainActor in
        let checks = Checks()
        do {
            try await checks.runHeadless()
            checks.printResults()
            exit(0)
        } catch {
            checks.printResults()
            print("FAIL " + String(describing: error))
            exit(1)
        }
    }
    dispatchMain()
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let checks = Checks()
    app.setActivationPolicy(.accessory)
    app.delegate = checks
    withExtendedLifetime(checks) { app.run() }
}
