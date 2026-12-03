import AppKit

extension Dictation {
    /// Where the finished text goes. True if it was pasted into a text box too, false if it is on the clipboard only,
    /// nil if Command-V was pressed for an app that does not say whether a text box took it.
    func deliver(_ text: String, to target: DictationPasteTarget?) throws -> Bool? {
        let incognito = Clipboard.incognito, saved = incognito ? Clipboard.save() : []
        var count: Int?, landed: Bool? = false
        // INCOGNITO: once it went into a text box, the clipboard gets back what it held before, half a second after
        // the app took the paste (or after 3 s if it never asks). If it went into no text box, it waits for you to
        // paste it, for 90 s at most. (macOS asks for the words only once this function has returned.)
        count = Clipboard.put(text, incognito: incognito, before: saved) {
            if landed != false, let count { Clipboard.restore(saved, after: 0.5, unlessChangedSince: count) }
        }
        guard let count else { throw CocoaError(.fileWriteUnknown) }
        if let target, UserDefaults.standard.bool(forKey: Prefs.paste) {
            landed = target.paste {
                let board = NSPasteboard.general
                return board.changeCount == count && board.types?.contains(.string) == true
            }
        }
        if incognito { Clipboard.restore(saved, after: landed == true ? 3 : 90, unlessChangedSince: count) }
        return landed
    }

    /// Pasting is switched on, but macOS does not let Notch press Command-V for another app: the Accessibility
    /// permission is missing, so the text stays on the clipboard only.
    var pasteNeedsAccessibility: Bool { UserDefaults.standard.bool(forKey: Prefs.paste) && !Permissions.trusted() }
}
