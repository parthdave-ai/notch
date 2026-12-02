import AppKit
import Carbon.HIToolbox

/// The editor that held the insertion point at Stop. Some browser and terminal editors expose only their window.
struct DictationPasteTarget {
    let app: NSRunningApplication
    let focus: Focus

    struct Focus {
        let window: CGWindowID?
        let field: AXUIElement?
        let acceptsText: Bool?

        /// A known field must remain the same. When the app never identified a field, require the same window.
        func stillAcceptsPaste(_ now: Focus) -> Bool {
            guard acceptsText != false, now.acceptsText != false else { return false }
            if let window, let other = now.window, window != other { return false }
            if let field {
                guard let current = now.field else { return false }
                return CFEqual(field, current)
            }
            return window != nil && window == now.window
        }

        static func acceptsText(role: String?, editable: Bool?, writableSelection: () -> Bool) -> Bool? {
            if let editable { return editable }
            if let role, [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole].contains(role) { return true }
            if writableSelection() { return true }
            // With accessibility partially exposed, these are containers around the editor or the entire page.
            // An identified button, list, static label, etc. remains ineligible for a paste.
            switch role {
            case nil, "AXUnknown", "AXApplication", "AXWindow", "AXWebArea", "AXGroup", "AXScrollArea", "AXLayoutArea": return nil
            default: return false
            }
        }
    }

    @MainActor static func capture(in app: NSRunningApplication) -> DictationPasteTarget? {
        guard valid(app), Permissions.trusted() else { return nil }
        return DictationPasteTarget(app: app, focus: readFocus(of: app))
    }

    private static func valid(_ app: NSRunningApplication) -> Bool {
        !app.isTerminated && !app.isHidden && app.processIdentifier != getpid()
    }

    private static func readFocus(of app: NSRunningApplication) -> Focus {
        let element = AXUIElementCreateApplication(app.processIdentifier)
        let limit: Float = 0.15
        AXUIElementSetMessagingTimeout(element, limit)
        let attributes = element.values([kAXFocusedUIElementAttribute, kAXFocusedWindowAttribute])
        func asElement(_ value: CFTypeRef?) -> AXUIElement? {
            guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
            let element = value as! AXUIElement
            AXUIElementSetMessagingTimeout(element, limit)
            return element
        }
        let field = asElement(attributes[0])
        let window = asElement(attributes[1])?.windowNumber ?? WindowList.numbers(onScreenFor: app.processIdentifier).first
        var acceptsText: Bool?
        if let field {
            let info = field.values([kAXRoleAttribute, "AXEditable"])
            acceptsText = Focus.acceptsText(role: info[0] as? String, editable: info[1] as? Bool) {
                field.settable(kAXSelectedTextAttribute)
            }
        }
        // In Finder, Command-V can copy files into the current directory. Only a known editor (e.g. rename) is safe.
        if acceptsText == nil && app.bundleIdentifier == "com.apple.finder" { acceptsText = false }
        return Focus(window: window, field: field, acceptsText: acceptsText)
    }

    /// Keep the application's usual paste behavior (selection replacement, undo, and editor-specific handlers).
    /// Event routing is process-specific so a notch panel or a newly activated app cannot receive this shortcut.
    @MainActor func paste(clipboardIsCurrent: () -> Bool) -> Bool? {
        let pid = app.processIdentifier
        guard Self.valid(app), Permissions.trusted(), NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return false }
        let now = Self.readFocus(of: app)
        guard focus.stillAcceptsPaste(now), NSWorkspace.shared.frontmostApplication?.processIdentifier == pid, clipboardIsCurrent(),
              let source = CGEventSource(stateID: .privateState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false) else { return false }
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.postToPid(pid)
        up.postToPid(pid)
        return now.acceptsText
    }
}
