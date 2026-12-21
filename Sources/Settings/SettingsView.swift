import SwiftUI
import ServiceManagement

/// Settings shares the app's controllers and preferences across pages.
struct SettingsView: View {
    let transcribe: Transcribe
    let dictation: Dictation
    let updates: AppUpdates
    private enum Page: String, CaseIterable {
        case notch = "Notch", speech = "Speech", recording = "Recording"
        case snapping = "Window Snapping", hyperKey = "Hyper Key", shortcuts = "Shortcuts", system = "System"
        var icon: String {
            switch self {
            case .notch: "macbook"
            case .speech: "waveform"
            case .recording: "video"
            case .snapping: "rectangle.split.2x1"
            case .hyperKey: "capslock"
            case .shortcuts: "keyboard"
            case .system: "gearshape"
            }
        }
    }
    @State private var page: Page = .notch
    @State private var files = false
    @AppStorage(Prefs.hidden) private var offNames = ""   // the parts switched off, as saved: e.g. "CAM,FAN"; the panel reads the same value
    private var switchedOff: Set<String> { Prefs.switchedOff(offNames) }
    @AppStorage(Prefs.quality) private var quality = "BALANCED"   // the recorder reads these two when a recording is set up
    @AppStorage(Prefs.fps) private var fps = 60
    @AppStorage(Prefs.option("MIC")) private var recordMic = true
    @AppStorage(Prefs.option("SOUND")) private var recordSound = true
    @State private var loginStatus = SMAppService.Status.notRegistered
    @State private var loginChangeFailed = false
    @State private var setting: String?   // the tool whose shortcut is waiting for a key press
    @State private var keys: Any?         // the watcher for that key press
    @AppStorage(Prefs.hyper) private var hyper = false   // Caps Lock is wanted as a hyper key
    @State private var hyperReadiness = FeatureReadiness.pending
    @AppStorage(Prefs.swipe) private var swipe = false   // two-finger swipes on a title bar move the window
    @AppStorage(Prefs.snapHaptics) private var snapHaptics = true
    @State private var swipeReadiness = FeatureReadiness.pending
    @State private var trackpad = true
    @State private var transcriptionIssue: String?
    @AppStorage(Prefs.paste) private var paste = true    // a dictation goes into the text box you are in, not only onto the clipboard
    @State private var locked = false     // pasting is wanted, but macOS has not allowed Notch to press keys yet
    @AppStorage(Prefs.hush) private var muteMac = true   // the Mac's own sound is switched off while you dictate
    @AppStorage(Prefs.clean) private var clean = true    // macOS takes background noise out of the microphone's sound
    @AppStorage(Prefs.hear) private var hear = false     // a dictation also writes down what the Mac plays, which then stays on
    @State private var deaf = false       // hearing the Mac is wanted, but macOS has not allowed it yet
    @AppStorage(Prefs.effects) private var effects = true   // the app's own ticks and clicks
    @AppStorage(Prefs.autoCopyResults) private var autoCopyResults = true
    @AppStorage(Prefs.incognito) private var incognito = false   // dictation and TEXT show nothing and make no sound
    @State private var looking = true     // the window is open, so what can change outside it is read again every second
    @State private var states: [Permissions.Kind: String] = [:]
    @State private var reportMessage: String?

    // What Settings calls a part where that is not just its name (the parts are `Parts`), and each shortcut (`Hotkeys.tools`).
    private let labels = ["MEM": "MEMORY", "TEMP": "TEMPERATURE", "FAN": "FAN / SWAP", "BAT": "BATTERY", "REC": "RECORD", "DICT": "DICTATE", "SCRIBE": "TRANSCRIBE", "CAM": "MIRROR", "TOP": "FREE"]
    private let shortcutLabels = ["SHOT": "SCREENSHOT", "TEXT": "COPY TEXT", "REC": "RECORD", "DICT": "DICTATE"]

    var body: some View {
        VStack(spacing: 0) {
            Group {
                if page == .hyperKey {
                    KeyboardPreview(enabled: hyper, readiness: hyperReadiness)
                } else {
                    SettingsPreview(switchedOff: switchedOff)
                }
            }
            .frame(height: 166)
            .padding(.horizontal, 14).padding(.top, 4)
            hairline
            pages
        }
        .font(mono(12)).lineLimit(1).foregroundStyle(.white)
        .tint(gray)
        .frame(width: 646, height: 572)
        .background(.black)
        .task(id: looking ? page : nil) { if looking { await refresh(page) } }
        .onAppear { looking = true }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
            guard !(note.object is NSPanel) else { return }   // this window came to the front: every other window Notch puts up is a floating panel
            looking = true
            reportMessage = nil
        }
        // Closing the window or clicking away while a row waits for keys puts the old shortcuts back to work.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in if setting != nil { listen(for: nil) } }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
            guard !(note.object is NSPanel) else { return }
            looking = false
            if setting != nil { listen(for: nil) }
        }
        .onDisappear { looking = false; if setting != nil { listen(for: nil) } }
    }

    private var pages: some View {
        // Keep one content width whether macOS shows an overlay scroller, a legacy scroller, or none.
        let trailingGutter = NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) + 16
        return HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Page.allCases, id: \.self) { item in
                    Button {
                        if setting != nil { listen(for: nil) }
                        page = item
                    } label: {
                        HStack(spacing: 9) {
                            Image(systemName: item.icon).frame(width: 17)
                                .foregroundStyle(.white.opacity(page == item ? 0.95 : 0.62))
                            Text(item.rawValue).font(.system(size: 13, weight: page == item ? .semibold : .regular))
                                .foregroundStyle(.white.opacity(page == item ? 1 : 0.84))
                        }
                        .padding(.horizontal, 8)
                        .frame(maxWidth: .infinity, minHeight: 35, alignment: .leading)
                        .background(page == item ? unlit : .clear, in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(page == item ? .isSelected : [])
                }
                Spacer(minLength: 12)
                quitButton
            }
            .padding(10).frame(width: 178)
            Rectangle().fill(unlit).frame(width: 0.5)
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text(page.rawValue).font(.system(size: 22, weight: .semibold)).accessibilityAddTraits(.isHeader)
                    Spacer()
                    if page == .hyperKey || page == .snapping {
                        Toggle(page == .hyperKey ? "Enable Hyper Key" : "Enable window snapping",
                               isOn: page == .hyperKey ? hyperBinding : swipeBinding)
                            .labelsHidden().toggleStyle(.switch).controlSize(.small)
                    }
                }
                .padding(.trailing, trailingGutter)
                GeometryReader { viewport in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            switch page {
                            case .notch:
                                gaugesAndTools
                            case .speech:
                                Picker("Speech source", selection: $files) {
                                    Text("Dictation").tag(false)
                                    Text("Files & links").tag(true)
                                }
                                .pickerStyle(.segmented).labelsHidden().padding(.bottom, 12)
                                settingsCard {
                                    if files { FileSpeechSettings(transcribe: transcribe).padding(.vertical, 7) }
                                    else { dictationSettings }
                                }
                            case .recording:
                                settingsCard { recording }
                                Label("Recordings save to Desktop", systemImage: "folder")
                                    .font(.system(size: 12)).foregroundStyle(.secondary).padding(.top, 12)
                            case .snapping:
                                settingsCard {
                                    switchRow("Trackpad Feedback", icon: "hand.tap", detail: "One light click when a snap lands", on: snapHaptics) { snapHaptics.toggle() }
                                }
                                .padding(.bottom, 12)
                                if looking { SnapGuide(enabled: swipe, readiness: swipeReadiness, hasTrackpad: trackpad) }
                            case .hyperKey:
                                HyperKeyGuide(enabled: hyper, readiness: hyperReadiness)
                            case .shortcuts:
                                shortcuts
                            case .system:
                                VStack(alignment: .leading, spacing: 12) {
                                    settingsCard { updateSettings }
                                    settingsCard { system }
                                    permissions
                                    report
                                }
                            }
                        }
                        .frame(width: max(0, viewport.size.width - trailingGutter), alignment: .leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .contentMargins(.bottom, 10, for: .scrollContent)
                    .id(page)
                }
            }
            .padding(.leading, 18).padding(.trailing, 10).padding(.vertical, 14)
        }
    }

    private var quitButton: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return Button { NSApp.terminate(nil) } label: {
            HStack(spacing: 8) {
                Text("Quit \(AppInfo.name)").font(.system(size: 13, weight: .medium))
                Spacer(minLength: 4)
                Text("⌘Q").font(.system(size: 11, weight: .regular)).foregroundStyle(.white.opacity(0.65)).accessibilityHidden(true)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 36)
            .background {
                shape.fill(.clear)
                    .glassEffect(.regular.interactive(), in: shape)
                    .overlay { shape.fill(.black.opacity(0.46)) }
                    .overlay { shape.strokeBorder(.white.opacity(0.32), lineWidth: 1) }
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Quit \(AppInfo.name)")
        .help("Quit \(AppInfo.name) (⌘Q)")
    }

    /// The top of the left pane: a switch for each part of the panel.
    @ViewBuilder private var gaugesAndTools: some View {
        title("GAUGES")
        settingsCard { pairs(Parts.gauges) }
        title("TOOLS").padding(.top, 14)
        settingsCard { pairs(Parts.tools, glyph: true) }
        if !switchedOff.contains("SCRIBE"), let transcriptionIssue {
            note(Text(transcriptionIssue), lamp: false).padding(.bottom, 4)
        }
    }

    private func settingsCard(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 0, content: content)
            .padding(.horizontal, 12).padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(white: 0.085), in: .rect(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.14)).allowsHitTesting(false) }
    }

    @ViewBuilder private var permissions: some View {
        title("PERMISSIONS")
        settingsCard {
            ForEach(Permissions.Kind.allCases, id: \.self) { kind in
                if kind != Permissions.Kind.allCases.first { Divider() }
                Button { Permissions.openSettings(for: kind) } label: {
                    HStack(spacing: 8) {
                        Text(kind.rawValue.capitalized)
                        Spacer()
                        Text((states[kind] ?? "…").capitalized).foregroundStyle(.secondary)
                        Image(systemName: "arrow.up.right.square").foregroundStyle(.secondary)
                    }
                    .font(.system(size: 13, weight: .medium))
                    .frame(minHeight: 32).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open " + kind.rawValue.capitalized + " in System Settings")
                .accessibilityValue(states[kind] ?? "Unknown")
            }
        }
    }

    @ViewBuilder private var report: some View {
        Button {
            let count = Clipboard.put(Report.text(.current(tempKeys: SMC.found, parts: Parts.gauges + Parts.tools)), incognito: false)
            reportMessage = count == nil ? "Couldn’t copy the report. Try again." : "Report copied to clipboard."
        } label: {
            Label("Copy Report", systemImage: "doc.on.doc")
        }
        .buttonStyle(.bordered)
        if let reportMessage { Text(reportMessage).font(.caption).foregroundStyle(.secondary) }
    }

    @ViewBuilder private var updateSettings: some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.triangle.2.circlepath")
                .font(.system(size: 17, weight: .medium))
                .frame(width: 32, height: 32)
                .background(.white.opacity(0.08), in: .rect(cornerRadius: 8))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Software Update").font(.system(size: 14, weight: .semibold))
                Text("Version " + AppInfo.version).font(.system(size: 12)).foregroundStyle(.secondary)
                    .help(AppInfo.versionLine)
            }
            Spacer(minLength: 4)
            Button {
                if updates.ready == nil { updates.check() } else { updates.install() }
            } label: {
                Text(updates.ready == nil ? "Check for Updates" : "Install and Restart")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.black)
            }
            .buttonStyle(.borderedProminent)
            .tint(.white)
            .disabled(updates.busy)
            .accessibilityLabel(updates.ready == nil ? "Check for updates" : "Install update and restart")
        }
        .padding(.vertical, 8)
        if let message = updates.message {
            Text(message).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(nil).padding(.bottom, 7)
        }
        if updates.offersManualDownload, let address = Bundle.main.object(forInfoDictionaryKey: "NotchDownloadURL") as? String,
           let url = URL(string: address) {
            SwiftUI.Link(destination: url) { Label("Download for Mac", systemImage: "arrow.down.circle") }
                .buttonStyle(.bordered)
                .padding(.bottom, 7)
        }
        Divider()
        switchRow("Automatic Updates", icon: "arrow.down.circle", on: updates.automatic) {
            updates.setAutomatic(!updates.automatic)
        }
    }

    /// A shortcut for each tool.
    @ViewBuilder private var shortcuts: some View {
        Text(setting == nil ? "Select a shortcut, then press the new keys." : "Use a modifier key. Press Esc to keep the current shortcut.")
            .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(nil).padding(.bottom, 10)
        settingsCard {
            ForEach(Hotkeys.tools, id: \.self) { name in
                if name != Hotkeys.tools.first { Divider() }
                let label = (shortcutLabels[name] ?? name).capitalized
                Button { listen(for: name) } label: {
                    HStack {
                        Text(label).font(.system(size: 13, weight: .medium))
                        Spacer()
                        Text(setting == name ? "Press keys" : Hotkeys.label(name))
                            .font(mono(12)).padding(.horizontal, 8).padding(.vertical, 3)
                            .background(.white.opacity(0.05), in: .rect(cornerRadius: 5))
                            .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(.white.opacity(0.24)) }
                    }
                    .frame(minHeight: 34).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Change " + label + " shortcut")
                .accessibilityValue(setting == name ? "Waiting for keys" : Hotkeys.label(name))
                if Hotkeys.taken.contains(name) { note(Text("SHORTCUT TAKEN"), lamp: false) }
            }
        }
    }

    private var hyperBinding: Binding<Bool> {
        Binding(get: { hyper }, set: { enabled in
            hyper = enabled
            if enabled { hyperReadiness = FeatureReadiness(error: Hyper.start(ask: true)) }
            else { Hyper.stop(); hyperReadiness = .pending }
        })
    }

    private var swipeBinding: Binding<Bool> {
        Binding(get: { swipe }, set: { enabled in
            swipe = enabled
            if enabled { swipeReadiness = FeatureReadiness(error: Swipe.start(ask: true)) }
            else { Swipe.stop(); swipeReadiness = .pending }
        })
    }

    /// Where a dictation goes, and what the Mac's sound does meanwhile.
    @ViewBuilder private var dictationSettings: some View {
        DictationModelMenu(dictation: dictation).padding(.vertical, 5)
        Divider()
        // Pasting is pressing Command-V for you. Switched off, the text still lands on the clipboard.
        switchRow("Paste into active field", on: paste) {
            paste.toggle()
            locked = paste && !Permissions.trusted(ask: true)
        }
        if locked { note(Text("NEEDS ACCESSIBILITY PERMISSION")) }
        switchRow("Mute the Mac while dictating", on: muteMac) {
            muteMac.toggle()
            dictation.updateMuting()
        }
        if hear { note(Text("NOT WHILE HEARING THE MAC")) }
        switchRow("Remove background noise", on: clean) { clean.toggle() }
            .help("When the Mac is muted, Dictate isolates your voice on the microphone input. When the speakers are audible, it also enables echo cancellation.")
        switchRow("Include the Mac’s audio", on: hear) {
            hear.toggle()
            dictation.setHearing(hear)
            deaf = hear && MacSound.allowed() == false
        }
        if deaf { note(Text("NEEDS SYSTEM AUDIO PERMISSION")) }
    }

    /// How a recording is made: its quality and frames a second.
    @ViewBuilder private var recording: some View {
        switchRow("Microphone", icon: "mic", detail: "Your voice · Follows input changes", on: recordMic) { recordMic.toggle() }
        Divider()
        switchRow("Computer Audio", icon: "speaker.wave.2", detail: "Calls and other audio playing on your Mac", on: recordSound) { recordSound.toggle() }
        Divider()
        let effective = RecordingQuality(saved: quality)
        choice("Quality", RecordingQuality.allCases.map(\.rawValue), effective.rawValue) { quality = $0 }
        Text(effective.resolutionLabel).font(mono(10)).foregroundStyle(.secondary).padding(.bottom, 7)
            .help("The size limits rotate for portrait selections. Smaller selections keep their native resolution.")
        Divider()
        choice("Frames per second", ["30", "60"], fps == 30 ? "30" : "60") { fps = Int($0) ?? 60 }
    }

    /// Login, sound and clipboard preferences.
    @ViewBuilder private var system: some View {
        // Only a copy in an Applications folder is opened at login (`LoginItem`).
        let registered = LoginItem.requested(loginStatus)
        switchRow("Start at Login", icon: "macwindow", on: registered) {
            loginStatus = LoginItem.set(!registered)
            loginChangeFailed = LoginItem.requested(loginStatus) == registered
        }
        .disabled(!AppInfo.inApplications && !registered)
        if loginChangeFailed { note(Text("MACOS COULD NOT CHANGE THE LOGIN ITEM")) }
        if loginStatus == .requiresApproval {
            Button("Approve in Login Items…") { LoginItem.openSettings() }.buttonStyle(.bordered)
        } else if !AppInfo.inApplications && !registered { note(Text("MOVE TO APPLICATIONS FIRST")) }
        Divider()
        switchRow("Sound Effects", icon: "speaker.wave.2", on: effects) {
            effects.toggle()
            if effects { Sound.prepare() }
        }
        Divider()
        switchRow("Automatically Copy Results", icon: "doc.on.clipboard", detail: "Screenshots, screen recordings and transcripts", on: autoCopyResults) {
            autoCopyResults.toggle()
        }
        Divider()
        switchRow("Incognito", icon: "eye.slash", detail: "Dictation and text capture", on: incognito) { incognito.toggle() }
    }

    private func switchRow(_ label: String, icon: String? = nil, detail: String? = nil, on: Bool,
                           change: @escaping () -> Void) -> some View {
        Toggle(isOn: Binding(get: { on }, set: { next in if next != on { change() } })) {
            HStack(spacing: 9) {
                if let icon {
                    Image(systemName: icon).font(.system(size: 13)).frame(width: 18)
                        .foregroundStyle(.secondary).accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(label).font(.system(size: 13, weight: .medium))
                    if let detail { Text(detail).font(.system(size: 11)).foregroundStyle(.secondary) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityLabel(label)
        .toggleStyle(.switch).controlSize(.small)
        .padding(.vertical, 7)
    }

    private func title(_ text: String) -> some View { heading(text).padding(.leading, 2).padding(.bottom, 7) }

    /// Small print under a row, in line with its words: past the lamp of a switch, or at the start of a row without one.
    private func note(_ text: Text, lamp: Bool = true) -> some View { caption(text).padding(.leading, lamp ? 25 : 8).padding(.top, 1) }

    private func part(_ name: String, glyph: Bool = false) -> some View {
        let label = name == "CPU" ? "CPU" : (labels[name] ?? name).capitalized
        let enabled = Binding(get: { !switchedOff.contains(name) }, set: { next in
            var off = switchedOff
            if next { off.remove(name) } else { off.insert(name) }
            withAnimation(spring) { offNames = off.sorted().joined(separator: ",") }
            if name == "DICT" {
                if next { dictation.prepareNextAppleSession() } else { dictation.switchedOff() }
            }
            if Hotkeys.tools.contains(name) { Hotkeys.apply() }
        })
        return Toggle(isOn: enabled) {
            HStack(spacing: 6) {
                if glyph { Glyph(name: name).accessibilityHidden(true) }
                Text(label).font(.system(size: 12, weight: .medium))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityLabel(label)
        .toggleStyle(.switch).controlSize(.mini)
        .padding(.vertical, 5)
    }

    /// The switches for a group of parts, two to a row.
    private func pairs(_ names: [String], glyph: Bool = false) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(stride(from: 0, to: names.count, by: 2)), id: \.self) { i in
                if i > 0 { Divider() }
                HStack(spacing: 20) {
                    part(names[i], glyph: glyph)
                    if i + 1 < names.count {
                        part(names[i + 1], glyph: glyph)
                    } else {
                        Color.clear.frame(maxWidth: .infinity, maxHeight: 0)   // an odd one out keeps to its own half
                    }
                }
            }
        }
    }

    /// A setting with a few fixed values, all visible side by side; the current one is lit.
    private func choice(_ title: String, _ options: [String], _ current: String, pick: @escaping (String) -> Void) -> some View {
        HStack(spacing: 10) {
            Text(title).font(.system(size: 13, weight: .medium))
            Spacer(minLength: 4)
            Picker(title, selection: Binding(get: { current }, set: pick)) {
                ForEach(options, id: \.self) { option in
                    Text(option.capitalized).tag(option)
                }
            }
            .labelsHidden().pickerStyle(.segmented).controlSize(.small).fixedSize()
            .accessibilityLabel(title)
        }
        .padding(.vertical, 7)
    }

    /// Waits for the next key press and makes it `tool`'s shortcut. A shortcut needs at least one of
    /// Control, Option, Shift or Command, so plain keys are ignored; Esc cancels.
    /// With nil it stops waiting and puts the stored shortcuts back to work.
    private func listen(for tool: String?) {
        endShortcutCapture()
        guard let tool else { return Hotkeys.apply() }
        guard let window = NSApp.keyWindow, !(window is NSPanel) else {
            return Hotkeys.apply()
        }
        setting = tool
        Hotkeys.clear()   // or pressing a current shortcut would run its tool instead of being read here
        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak window] event in
            guard let window, window.isKeyWindow, event.window === window else { return event }
            let cancelled = event.keyCode == EventCodes.escape
            guard cancelled || !event.modifierFlags.intersection([.control, .option, .shift, .command]).isEmpty else { return nil }
            endShortcutCapture()
            if cancelled { Hotkeys.apply() } else { Hotkeys.save(tool, from: event) }
            return nil
        }
    }

    private func endShortcutCapture() {
        keys.map(NSEvent.removeMonitor)
        keys = nil
        setting = nil
    }

    /// Retry enabled features while Settings is visible. Only the page displaying a system value polls for it.
    private func refresh(_ visiblePage: Page) async {
        while looking, !Task.isCancelled {
            if hyper { hyperReadiness = Hyper.running ? .active : FeatureReadiness(error: Hyper.start(ask: false)) }
            if swipe { swipeReadiness = Swipe.running ? .active : FeatureReadiness(error: Swipe.start(ask: false)) }
            switch visiblePage {
            case .system:
                let words = await Task.detached(priority: .utility) { Self.permissionWords() }.value
                guard !Task.isCancelled else { return }
                states = words
                refreshLogin()
            case .snapping:
                let connected = await Task.detached(priority: .utility) { Hardware.hasTrackpad }.value
                guard !Task.isCancelled else { return }
                trackpad = connected
            case .speech where !files:
                let checkAudio = hear
                let denied = await Task.detached(priority: .utility) { checkAudio && MacSound.allowed() == false }.value
                guard !Task.isCancelled else { return }
                deaf = hear && denied
                locked = paste && !Permissions.trusted()
            case .notch where !switchedOff.contains("SCRIBE"):
                let model = transcribe.model
                let issue = await Task.detached(priority: .utility) { model.provider.setupIssue }.value
                guard !Task.isCancelled else { return }
                if transcribe.model == model { transcriptionIssue = issue }
            default: break
            }
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
        }
    }

    private func refreshLogin() {
        let status = LoginItem.status
        if status != loginStatus { loginChangeFailed = false }
        loginStatus = status
    }

    /// Where each permission stands now, as the word the block shows: ON, OFF, NOT ASKED, or UNKNOWN. Asks nothing.
    nonisolated private static func permissionWords() -> [Permissions.Kind: String] {
        Dictionary(uniqueKeysWithValues: Permissions.Kind.allCases.map { ($0, Permissions.word(Permissions.state(of: $0))) })
    }

}
