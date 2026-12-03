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
    @State private var loginStatus = SMAppService.Status.notRegistered
    @State private var loginChangeFailed = false
    @State private var setting: String?   // the tool whose shortcut is waiting for a key press
    @State private var keys: Any?         // the watcher for that key press
    @AppStorage(Prefs.hyper) private var hyper = false   // Caps Lock is wanted as a hyper key
    @State private var hyperReadiness = FeatureReadiness.pending
    @AppStorage(Prefs.swipe) private var swipe = false   // two-finger swipes on a title bar move the window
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
        .tint(.gray)
        .frame(width: 646, height: 548)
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
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Page.allCases, id: \.self) { item in
                    Button {
                        if setting != nil { listen(for: nil) }
                        page = item
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: item.icon).frame(width: 17)
                            Text(item.rawValue).fixedSize(horizontal: true, vertical: false)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 8).frame(height: 35)
                        .background(page == item ? unlit : .clear, in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(page == item ? .isSelected : [])
                }
                Spacer(minLength: 12)
                quitButton
            }
            .padding(10).frame(width: 191)
            Rectangle().fill(unlit).frame(width: 0.5)
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text(page.rawValue).font(mono(21).weight(.semibold)).accessibilityAddTraits(.isHeader)
                    Spacer()
                    if page == .hyperKey || page == .snapping {
                        Toggle(page == .hyperKey ? "Enable Hyper Key" : "Enable window snapping",
                               isOn: page == .hyperKey ? hyperBinding : swipeBinding)
                            .labelsHidden().toggleStyle(.switch).controlSize(.small)
                    }
                }
                .padding(.horizontal, 8)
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
                            .pickerStyle(.segmented).labelsHidden().padding(.horizontal, 8).padding(.bottom, 16)
                            if files { FileSpeechSettings(transcribe: transcribe) } else { dictationSettings }
                        case .recording:
                            recording
                            rule
                            caption(Text("RECORDINGS SAVE TO DESKTOP")).padding(.leading, 8)
                        case .snapping:
                            if looking { SnapGuide(enabled: swipe, readiness: swipeReadiness, hasTrackpad: trackpad) }
                        case .hyperKey:
                            HyperKeyGuide(enabled: hyper, readiness: hyperReadiness)
                        case .shortcuts:
                            shortcuts
                        case .system:
                            updateSettings
                            rule
                            system
                            rule
                            permissions
                            rule
                            report
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .id(page)
            }
            .padding(.horizontal, 15).padding(.vertical, 12)
        }
    }

    private var quitButton: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return Button { NSApp.terminate(nil) } label: {
            HStack(spacing: 8) {
                Image(systemName: "power")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(red)
                    .accessibilityHidden(true)
                Text("Quit \(AppInfo.name)").font(mono(13).weight(.semibold))
                Spacer(minLength: 4)
                Text("⌘Q").font(mono(11)).foregroundStyle(.white.opacity(0.78)).accessibilityHidden(true)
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
        pairs(Parts.gauges)
        rule
        title("TOOLS")
        pairs(Parts.tools, glyph: true)
        if !switchedOff.contains("SCRIBE"), let transcriptionIssue {
            note(Text(transcriptionIssue), lamp: false).padding(.bottom, 4)
        }
    }

    /// Where each permission stands, ON, OFF or NOT ASKED, and a way to its list in System Settings.
    @ViewBuilder private var permissions: some View {
        title("PERMISSIONS")
        caption(Text("PRESS A ROW FOR SYSTEM SETTINGS")).padding(.leading, 8).padding(.bottom, 6)
        ForEach(Permissions.Kind.allCases, id: \.self) { kind in
            row { Permissions.openSettings(for: kind) } label: {
                Text(kind.rawValue)
                Spacer()
                Text(states[kind] ?? "…")
            }
        }
    }

    /// COPY REPORT keeps diagnostics on the clipboard.
    @ViewBuilder private var report: some View {
        // What this Mac is and how the app is set up, as plain text to paste into an issue on GitHub. It only goes on the clipboard.
        row {
            let count = Clipboard.put(Report.text(.current(tempKeys: SMC.found, parts: Parts.gauges + Parts.tools)), incognito: false)
            reportMessage = count == nil ? "COULD NOT COPY REPORT · TRY AGAIN" : "ON THE CLIPBOARD · NOTHING SENT"
        } label: {
            Text("COPY REPORT")
        }
        if let reportMessage { caption(Text(reportMessage)).padding(.leading, 8) }
    }

    @ViewBuilder private var updateSettings: some View {
        HStack {
            Text(AppInfo.versionLine)
            Spacer()
            Button {
                if updates.ready == nil { updates.check() } else { updates.install() }
            } label: {
                Label(updates.ready == nil ? "Check for Updates" : "Install and Restart",
                      systemImage: updates.ready == nil ? "arrow.clockwise" : "arrow.down.circle")
            }
            .buttonStyle(.bordered)
            .disabled(updates.busy)
            .accessibilityLabel(updates.ready == nil ? "Check for updates" : "Install update and restart")
        }
        .padding(.horizontal, 8).padding(.bottom, 6)
        row(on: updates.automatic) { updates.setAutomatic(!updates.automatic) } label: {
            lamp(updates.automatic)
            Text("AUTOMATIC UPDATES")
        }
        if let message = updates.message { note(Text(message)) }
    }

    /// A shortcut for each tool.
    @ViewBuilder private var shortcuts: some View {
        // Press a row, then the new keys. While a row waits, the caption says what counts as keys.
        caption(Text(setting == nil ? "PRESS A ROW, THEN THE NEW KEYS" : "WITH ⌃⌥⇧⌘ · ESC KEEPS OLD")).padding(.leading, 8).padding(.bottom, 6)
        ForEach(Hotkeys.tools, id: \.self) { name in
            row { listen(for: name) } label: {
                Text(shortcutLabels[name] ?? name)
                Spacer()
                Text(setting == name ? "PRESS KEYS" : Hotkeys.label(name))
            }
            // macOS refused these keys, so they do nothing; another row here may already have them.
            if Hotkeys.taken.contains(name) { note(Text("SHORTCUT TAKEN"), lamp: false) }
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
        DictationModelMenu(dictation: dictation)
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
        switchRow("Include the Mac’s audio", on: hear) {
            hear.toggle()
            dictation.setHearing(hear)
            deaf = hear && MacSound.allowed() == false
        }
        if deaf { note(Text("NEEDS SYSTEM AUDIO PERMISSION")) }
    }

    /// How a recording is made: its quality and frames a second.
    @ViewBuilder private var recording: some View {
        let effective = RecordingQuality(saved: quality)
        choice("QUALITY", RecordingQuality.allCases.map(\.rawValue), effective.rawValue) { quality = $0 }
        note(Text(effective.resolutionLabel), lamp: false)
            .help("The size limits rotate for portrait selections. Smaller selections keep their native resolution.")
        choice("FRAMES / SEC", ["30", "60"], fps == 30 ? "30" : "60") { fps = Int($0) ?? 60 }
    }

    /// Starting at login, the app's own sounds and INCOGNITO.
    @ViewBuilder private var system: some View {
        // Only a copy in an Applications folder is opened at login (`LoginItem`).
        let registered = LoginItem.requested(loginStatus)
        row(on: registered) {
            loginStatus = LoginItem.set(!registered)
            loginChangeFailed = LoginItem.requested(loginStatus) == registered
        } label: {
            lamp(registered)
            Text("START AT LOGIN")
        }
        .disabled(!AppInfo.inApplications && !registered)
        if loginChangeFailed { note(Text("MACOS COULD NOT CHANGE THE LOGIN ITEM")) }
        if loginStatus == .requiresApproval {
            row { LoginItem.openSettings() } label: {
                Label("Approve in Login Items…", systemImage: "arrow.up.right.square")
            }
        } else if !AppInfo.inApplications && !registered { note(Text("MOVE TO APPLICATIONS FIRST")) }
        row(on: effects) {
            effects.toggle()
            if effects { Sound.prepare() }
        } label: {
            lamp(effects)
            Text("SOUND EFFECTS")
        }
        // Dictation and TEXT work as always, unseen and unheard: no strip, no band, no dim, no lines, no sounds.
        // A problem is still said under the notch.
        row(on: incognito) { incognito.toggle() } label: {
            lamp(incognito)
            Text("INCOGNITO")
            Spacer()
            Text("DICTATE · TEXT")
        }
    }

    private func switchRow(_ label: String, on: Bool, change: @escaping () -> Void) -> some View {
        Toggle(isOn: Binding(get: { on }, set: { next in if next != on { change() } })) {
            Text(label).frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(.switch).controlSize(.small)
        .padding(.horizontal, 8).padding(.vertical, 7)
    }

    private func title(_ text: String) -> some View { heading(text).padding(.leading, 8).padding(.bottom, 6) }

    /// Small print under a row, in line with its words: past the lamp of a switch, or at the start of a row without one.
    private func note(_ text: Text, lamp: Bool = true) -> some View { caption(text).padding(.leading, lamp ? 25 : 8).padding(.top, 1) }

    /// The line between sections.
    private var rule: some View { hairline.padding(.horizontal, 8).padding(.vertical, 10) }

    /// One row that does something when pressed. With `on` it is a switch: white when on, grey when off.
    private func row(on: Bool? = nil, action: @escaping () -> Void, @ViewBuilder label: () -> some View) -> some View {
        Key(on: on, action: action) {
            HStack(spacing: 9, content: label)
                .padding(.horizontal, 8).padding(.vertical, 5)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// The switch for one part of the panel: a square that is solid when the part is shown, its picture if it is a tool, its name.
    private func part(_ name: String, glyph: Bool = false) -> some View {
        let shown = !switchedOff.contains(name)
        return row(on: shown) {
            var off = switchedOff
            if off.remove(name) == nil { off.insert(name) }
            withAnimation(spring) { offNames = off.sorted().joined(separator: ",") }
            if name == "DICT", off.contains(name) { dictation.switchedOff() }
            if Hotkeys.tools.contains(name) { Hotkeys.apply() }
        } label: {
            lamp(shown)
            if glyph { Glyph(name: name) }
            Text(labels[name] ?? name)
        }
    }

    /// The switches for a group of parts, two to a row.
    private func pairs(_ names: [String], glyph: Bool = false) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(stride(from: 0, to: names.count, by: 2)), id: \.self) { i in
                HStack(spacing: 0) {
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
        HStack(spacing: 0) {
            Text(title)
            Spacer()
            HStack(spacing: 0) {
                ForEach(options, id: \.self) { option in
                    Key(on: option == current, lit: true) { pick(option) } label: {
                        Text(option).font(mono(11)).tracking(1)
                            .padding(.leading, 8).padding(.trailing, 7).padding(.vertical, 3)   // tracking adds a point after the last letter
                    }
                    .overlay(alignment: .leading) {
                        if option != options[0] { Rectangle().fill(.white).frame(width: 0.5).allowsHitTesting(false) }
                    }
                }
            }
            .overlay { Outline().allowsHitTesting(false) }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(title)
        }
        .padding(.horizontal, 8).padding(.vertical, 3)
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
