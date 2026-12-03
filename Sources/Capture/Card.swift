import SwiftUI
import UniformTypeIdentifiers

/// What a finished SHOT or REC left on the Desktop, shown for 6 seconds at the bottom-left of the
/// screen it came from. On top, what it is: a recording's length or a shot's size in pixels, and how
/// big the file is. Under that a small picture, then the keys.
///
/// COMPRESS makes a smaller copy of a recording, for sending. While it works, ten cells along the
/// bottom show progress. The original stays on the Desktop and the card offers the finished copy.
struct Card: View {
    let file: URL
    let picture: CGImage?
    let title: String      // a recording's length, like "31:36", or a shot's size in pixels, like "2998 × 1946"
    let recording: Bool
    let bytes: Int         // how big the file is
    @State private var shown = false   // slid in
    @State private var hot = false     // screenshot previews wait while hovered
    let result: RecordingResult
    private static let recordingWidth: CGFloat = 352
    private var width: CGFloat { recording ? Self.recordingWidth : Self.width }
    private static var destinationPicker: NSSavePanel?
    static var pickingDestination: Bool { destinationPicker != nil }
    private static let files = RecordingFileWork()
    static var hasPendingFileWork: Bool { files.hasPending || pickingDestination }
    private static var current: RecordingResult?
    private final class ResultPanel: NSPanel {
        override var canBecomeKey: Bool { (contentView as? FirstClickHost<Card>)?.rootView.recording == true }
    }
    private static let panel: NSPanel = {
        let panel = ResultPanel(floating: .zero, level: .statusBar)
        panel.becomesKeyOnlyIfNeeded = true
        return panel
    }()
    static let width: CGFloat = 190, edge: CGFloat = 14   // the restart card has the same width and margin (Restart.swift)
    static var isBusy: Bool { current?.busy == true }
    static func isRecovered(_ file: URL) -> Bool { file.deletingLastPathComponent().lastPathComponent.hasPrefix(".notch-recording-") }

    /// Clears the card immediately if it is not currently compressing, making room for another bottom-left card.
    static func dismissIfIdle() {
        guard !isBusy else { return }
        remove()
    }

    private static func remove() {
        let wasKey = panel.isKeyWindow
        current = nil
        panel.orderOut(nil)
        panel.contentView = nil
        if wasKey { (NSApp.delegate as? AppDelegate)?.restoreFocus() }
    }

    static func finishForQuit() async {
        await files.finishForQuit {
            destinationPicker?.cancel(nil)
            remove()
        }
    }

    /// Slides a card in for `file`, in place of any card still up, unless that one is compressing.
    /// Returns true if the card was shown, false if another compression is currently holding the card.
    @discardableResult static func show(_ file: URL, picture: CGImage?, title: String, recording: Bool = false, on screen: NSScreen) -> Bool {
        guard !files.finishingForQuit, !isBusy else { return false }
        TranscriptCard.dismiss()
        Restart.dismiss()
        // The window is a fixed see-through canvas, tall enough for the card at its tallest and wider
        // by a margin, for the spring carries the card a few points past its place as it lands.
        // The card slides and grows inside it; clicks on the empty part fall through.
        let result = RecordingResult(files: files)
        current = result
        panel.contentView = FirstClickHost(rootView: Card(file: file, picture: picture, title: title, recording: recording, bytes: weight(of: file), result: result))
        panel.setFrame(CGRect(x: screen.visibleFrame.minX, y: screen.visibleFrame.minY, width: edge + (recording ? recordingWidth : width) + edge, height: edge + 210), display: true)
        panel.orderFrontRegardless()
        return true
    }

    var body: some View {
        let file = result.compressed?.file ?? self.file
        VStack(spacing: 0) {
            if recording {
                recordingHeader(file)
                hairline
                if result.job != nil { working.padding(8) }
                else { recordingActions(file) }
            } else {
                HStack(spacing: 7) {
                    Text(result.notice ?? title)
                    Spacer(minLength: 0)
                    Text(Format.fileSize(bytes))
                }
                .font(mono(15)).tracking(0).frame(height: 30).padding(.horizontal, 8)
                thumbnail(file, width: Self.width - 16, height: 104)
                keys(file).padding(.top, 4)
            }
        }
        .font(mono(11)).tracking(recording ? 0 : 1).foregroundStyle(.white).lineLimit(1)
        .frame(width: width)
        .background(.black)
        .overlay(alignment: .bottomLeading) {
            Countdown(paused: !shown || (recording ? result.dismissAfter == nil : hot), seconds: result.dismissAfter ?? 6) {
                if !result.busy { leave() }
            }.id(result.countdownID)
        }
        .onHover { inside in
            if recording, inside, !hot, shown { result.restartCountdown() }
            hot = inside
        }
        .allowsHitTesting(shown)
        .offset(x: shown ? 0 : -Card.edge - width)
        .padding([.leading, .bottom], Card.edge)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .onAppear { withAnimation(spring) { shown = true } }
    }

    private func thumbnail(_ url: URL, width: CGFloat, height: CGFloat) -> some View {
        unlit.frame(width: width, height: height)
            .overlay { picture.map { Image(decorative: $0, scale: 1).resizable().interpolation(.high).aspectRatio(contentMode: .fill) } }
            .clipped().contentShape(Rectangle())
            .onTapGesture { NSWorkspace.shared.open(url) }
            .onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }
            .accessibilityLabel("Open " + url.lastPathComponent)
    }

    private func recordingHeader(_ url: URL) -> some View {
        HStack(spacing: 12) {
            thumbnail(url, width: 95, height: 59)
                .clipShape(RoundedRectangle(cornerRadius: 4))
            VStack(alignment: .leading, spacing: 5) {
                Text(result.notice ?? (result.job != nil ? "Compressing…" : Self.isRecovered(url) ? "Saved in recovery folder" : "Saved to Desktop"))
                    .font(mono(13).weight(.semibold))
                Text(url.lastPathComponent).truncationMode(.middle)
                if result.pasteHint { Text("⌘V to paste").foregroundStyle(gray) }
                else {
                    Text(title + "  ·  " + Format.fileSize(result.compressed?.bytes ?? bytes)
                        + (result.compressed.map { "  ·  " + String(Preset.saved($0.bytes, of: bytes)) + "% smaller" } ?? ""))
                        .foregroundStyle(gray)
                }
            }
            Spacer(minLength: 0)
            Button(action: leave) {
                Image(systemName: "xmark").font(.system(size: 11, weight: .semibold))
                    .frame(width: 24, height: 24).contentShape(Rectangle())
            }
            .buttonStyle(.plain).keyboardShortcut(.cancelAction)
            .accessibilityLabel("Dismiss recording notification")
            .help("Dismiss recording notification")
        }
        .padding(10)
    }

    private func recordingActions(_ url: URL) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                RecordingAction(name: result.compressed == nil ? "Copy file" : "Copy smaller file", icon: "doc.on.doc") {
                    let copied = copy(url)
                    result.feedback(copied ? "File copied" : "Copy failed", paste: copied)
                }
                if result.compressed == nil {
                    divider
                    RecordingAction(name: "Compress", icon: "arrow.down.right.and.arrow.up.left") { compress() }
                }
                divider
                RecordingAction(name: "Show in Finder", icon: "folder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                divider
                RecordingAction(name: "More", icon: "ellipsis") { result.more.toggle(); result.restartCountdown() }.frame(width: 44)
            }
            if result.more {
                hairline
                HStack(spacing: 12) {
                    Button("Save a copy as…") { saveCopy(url) }
                    Spacer()
                    Button("Move to Trash") {
                        do { try FileManager.default.trashItem(at: url, resultingItemURL: nil); leave() }
                        catch { result.feedback("Couldn’t move to Trash") }
                    }
                }
                .buttonStyle(.plain).padding(.horizontal, 10).frame(height: 30)
            }
        }
        .disabled(result.saving)
        .padding(.bottom, 3)
    }

    private var divider: some View { Rectangle().fill(unlit).frame(width: 0.5, height: 33) }

    private func saveCopy(_ url: URL) {
        guard !Self.files.finishingForQuit, !Self.isBusy, !Self.pickingDestination else { return }
        let picker = NSSavePanel()
        picker.title = "Save a copy of the recording"
        picker.nameFieldStringValue = url.lastPathComponent
        if let type = UTType(filenameExtension: url.pathExtension) { picker.allowedContentTypes = [type] }
        picker.canCreateDirectories = true
        result.more = false
        result.saving = true
        Self.destinationPicker = picker
        NSApp.activate(ignoringOtherApps: true)
        picker.begin { response in
            Self.destinationPicker = nil
            DispatchQueue.main.async { (NSApp.delegate as? AppDelegate)?.restoreFocus() }
            guard response == .OK, let destination = picker.url else {
                result.saving = false
                result.restartCountdown()
                return
            }
            result.saveCopy(from: url, to: destination)
        }
    }

    private func keys(_ file: URL) -> some View {
        HStack(spacing: 0) {
            key("COPY") { if !copy(file) { result.feedback("Copy failed") } }
            key("SHOW") { NSWorkspace.shared.activateFileViewerSelecting([file]) }
            Spacer(minLength: 0)
            Cross {
                do { try FileManager.default.trashItem(at: file, resultingItemURL: nil); leave() }
                catch { result.feedback("Trash failed") }
            }
            .accessibilityLabel("Move screenshot to Trash").help("Move screenshot to Trash")
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.leading, 2).padding(.bottom, 6)   // 2pt and the key's own 6 put the first word on the picture's left edge
    }

    /// Shows the time left, a separate cancellation action, and the ten progress cells.
    private var working: some View {
        let clamped = result.fraction
        let left = max(0, Int(Date().timeIntervalSince(result.began) * (1 - clamped) / max(clamped, 0.001)))
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                plain(Text(clamped > 0.03 ? Format.duration(left) + " LEFT" : " ")).foregroundStyle(gray)
                Spacer(minLength: 0)
                Button("Cancel") { result.cancelCompression() }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Cancel compression").help("Cancel compression")
            }
            .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 2) {
                ForEach(0..<10, id: \.self) { i in Rectangle().fill(i < Int(clamped * 10) ? .white : unlit) }
            }
            .frame(height: 26)
        }
    }

    /// A text key. Four of them and the × share 190 points, so they sit a little closer than keys elsewhere.
    private func key(_ title: String, _ action: @escaping () -> Void) -> some View {
        Key(action: action) { Text(title).fixedSize().padding(.leading, 6).padding(.trailing, 5).padding(.vertical, 3) }
    }

    /// Makes the smaller copy next to the original, under the same name with "small" added (numbered if taken).
    private func compress() {
        result.compress({ progress in
            try await Compress.run(file, beside: file, progress: progress)
        }, failed: { error in
            Log.failed(.capture, "COMPRESS could not make the smaller copy", error: error)
        })
    }

    /// A shot goes on the clipboard as the picture itself, a recording as its file.
    @discardableResult private func copy(_ file: URL) -> Bool {
        if !recording {
            guard let data = try? Data(contentsOf: file) else { return false }
            NSPasteboard.general.clearContents()
            return NSPasteboard.general.setData(data, forType: .png)
        } else {
            guard (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { return false }
            NSPasteboard.general.clearContents()
            return NSPasteboard.general.writeObjects([file as NSURL])
        }
    }

    /// Closing a notification leaves its file operation running. A replacement card owns its own deadline.
    private func leave() {
        guard shown, Self.current === result else { return }
        withAnimation(.easeOut(duration: 0.15)) { shown = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            if Self.current === result { Self.remove() }
        }
    }
}

/// The screenshot Trash key goes red under the pointer.
private struct Cross: View {
    let action: () -> Void
    @State private var hot = false

    var body: some View {
        Glyph(name: "X").padding(.leading, 3).padding(.trailing, 5).frame(maxHeight: .infinity)   // the cross's right tip meets the picture's right edge
            .background(hot ? red : .clear)
            .contentShape(Rectangle())
            .key($hot, action: action)
    }
}

/// The white line along the card's bottom edge: as wide as the card, it shrinks to nothing in 6 seconds, waiting while `paused`.
/// The restart card has one too.
struct Countdown: View {
    let paused: Bool
    let done: () -> Void
    let seconds: Double
    @State private var left: Double

    init(paused: Bool, seconds: Double = 6, done: @escaping () -> Void) {
        self.paused = paused
        self.seconds = seconds
        self.done = done
        _left = State(initialValue: seconds)
    }

    var body: some View {
        Rectangle().fill(.white).frame(height: 2).scaleEffect(x: left / seconds, anchor: .leading)
            .task(id: paused) {
                // 30 steps a second, and only this line is redrawn. A change of `paused` restarts the loop.
                // Each step takes off the time that really passed; a sleep always runs a little long.
                var last = Date()
                while !paused, left > 0, (try? await Task.sleep(for: .milliseconds(33))) != nil {
                    left = max(0, left - Date().timeIntervalSince(last))
                    last = Date()
                    if left <= 0 { done() }
                }
            }
    }
}

/// How many bytes `file` holds right now, asked fresh each time, for a file that is still being written.
private func weight(of file: URL) -> Int {
    ((try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? Int) ?? 0
}
