import AppKit

/// Snapshot the actual dragging session. Its pasteboard can go away as soon as the drop returns.
struct MediaDrop {
    let files: [URL]
    let link: String?

    init(_ board: NSPasteboard) {
        let urls = (board.readObjects(forClasses: [NSURL.self]) as? [URL]) ?? []
        files = urls.filter { $0.isFileURL && Link.isRecording($0) }
        link = urls.contains(where: \.isFileURL) ? nil
            : Link.web(in: urls.first?.absoluteString ?? board.string(forType: .string) ?? "")
    }

    var offersCompression: Bool { files.contains(where: Preset.reads) }
    var supported: Bool { offersCompression || (!Prefs.isSwitchedOff("SCRIBE") && (!files.isEmpty || link != nil)) }
}

/// Keep the destination on the panel while SwiftUI replaces the gauges, drop band, chooser and meter.
@MainActor final class Catch: NSObject, NSWindowDelegate, NSDraggingDestination {
    let transcribe: Transcribe
    let shrink: Shrink
    private var drag: MediaDrop?
    private var sequence: Int?

    init(transcribe: Transcribe, shrink: Shrink) {
        self.transcribe = transcribe
        self.shrink = shrink
    }

    func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        drag = nil
        return draggingUpdated(sender)
    }

    func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard let window = sender.draggingDestinationWindow,
              abs(sender.draggingLocation.x - window.frame.width / 2) < Transcribe.reach.width,
              sender.draggingLocation.y >= window.frame.height - Transcribe.reach.height else {
            transcribe.over = false
            return []
        }
        if sequence != sender.draggingSequenceNumber || drag == nil {
            let item = MediaDrop(sender.draggingPasteboard)
            guard item.supported else { return [] }
            drag = item
            sequence = sender.draggingSequenceNumber
            transcribe.video = item.offersCompression
        }
        transcribe.over = true
        return .copy
    }

    func draggingExited(_ sender: NSDraggingInfo?) { clear() }
    func draggingEnded(_ sender: NSDraggingInfo) { clear() }

    private func clear() {
        drag = nil
        sequence = nil
        transcribe.over = false
        transcribe.near = false
    }

    func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { draggingUpdated(sender) == .copy }

    func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer { clear() }
        guard draggingUpdated(sender) == .copy, let drag else { return false }
        return receive(drag)
    }

    func receive(_ item: MediaDrop) -> Bool {
        guard item.supported else { return false }
        if item.offersCompression {
            shrink.offer(item.files)
            return true
        }
        return transcribe.drop(item)
    }
}
