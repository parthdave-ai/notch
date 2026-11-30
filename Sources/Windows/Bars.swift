import AppKit

/// Verifies through Accessibility that a gesture began on the top title-bar section of a real, top-level, resizable
/// application window — never on a sub-window (sheet, dialog, popover, floating panel, child window, or fixed-size
/// settings/about window) and never inside window content below the top section.
///
/// Looks up the window under the gesture off the event tap, then asks its native `AXWindow` for title-bar geometry.
/// This avoids waking the content accessibility tree in Chromium and Electron apps.
enum Bars {
    private static let queue = DispatchQueue(label: "notch.bars", qos: .userInteractive)
    private static let timeout: Float = 0.18
    private static var entry: FullScreenEntry?   // only touched on queue

    static func remember(_ target: Target, at point: CGPoint, since: Double) {
        queue.async { entry = FullScreenEntry(window: target, point: point, since: since) }
    }

    static func forgetEntry() { queue.async { entry = nil } }

    /// Capture the real green button before mouse-up starts moving the window.
    static func mouseDown(at point: CGPoint, modified: Bool) {
        let since = CACurrentMediaTime()
        queue.async {
            entry = nil
            guard !modified, CACurrentMediaTime() - since < 0.22,
                  let target = candidate(at: point), !target.fullScreen else { return }
            let root = AXUIElementCreateApplication(target.app)
            AXUIElementSetMessagingTimeout(root, timeout)
            guard let window = findWindow(in: root, for: target, by: since + 0.22),
                  window.bool("AXFullScreen") != true else { return }
            for name in [kAXFullScreenButtonAttribute, kAXZoomButtonAttribute] {
                if let button = window.element(name, limit: timeout), button.frame?.contains(point) == true {
                    entry = FullScreenEntry(window: target, point: point, since: since)
                    return
                }
            }
        }
    }

    private static func candidate(at point: CGPoint) -> Target? {
        var display = CGDirectDisplayID(0), found = UInt32(0)
        if CGGetDisplaysWithPoint(point, 1, &display, &found) != .success || found == 0 { display = CGMainDisplayID() }
        return WindowList.target(at: point, on: CGDisplayBounds(display), fullScreen: Spaces.fullScreen(on: display),
                                 in: WindowList.read(), ownApp: getpid(), cursorLevel: Int(CGWindowLevelForKey(.cursorWindow)))
    }

    static func ask(at point: CGPoint, scroll: Bool, answer: @escaping (Target?) -> Void) {
        let began = CACurrentMediaTime()
        let deadline = began + 0.22
        queue.async {
            guard CACurrentMediaTime() < deadline,
                  !CGEventSource.buttonState(.combinedSessionState, button: .left),
                  !CGEventSource.buttonState(.combinedSessionState, button: .right) else { return answer(nil) }
            if let recent = entry {
                entry = nil
                if scroll, PrivateCalls.windowNumber != nil, let target = recent.target(at: point, now: began, frontApp: NSWorkspace.shared.frontmostApplication?.processIdentifier) {
                    return answer(target)
                }
            }
            guard let target = candidate(at: point),
                  verify(at: point, for: target, by: deadline) else { return answer(nil) }
            answer(target)
        }
    }

    private static func verify(at point: CGPoint, for target: Target, by deadline: Double) -> Bool {
        guard CACurrentMediaTime() < deadline else { return false }
        let root = AXUIElementCreateApplication(target.app)
        AXUIElementSetMessagingTimeout(root, timeout)

        if target.fullScreen {
            return hasFullScreenWindow(in: root, for: target, by: deadline)
        }

        guard let window = findWindow(in: root, for: target, by: deadline), CACurrentMediaTime() < deadline else { return false }
        AXUIElementSetMessagingTimeout(window, timeout)

        let attrs = [
            kAXRoleAttribute, kAXSubroleAttribute, kAXModalAttribute, kAXParentAttribute,
            kAXPositionAttribute, kAXSizeAttribute, "AXFullScreen",
            kAXCloseButtonAttribute, kAXMinimizeButtonAttribute, kAXZoomButtonAttribute, kAXFullScreenButtonAttribute,
            "AXSheets",
        ]
        let values = window.values(attrs)
        let parent = asElement(values[3])
        let fullScreen = (values[6] as? Bool) == true
        let closeButton = asElement(values[7])
        let minimizeButton = asElement(values[8])
        let zoomButton = asElement(values[9])
        let fullScreenButton = asElement(values[10])
        guard let wf = frame(position: values[4], size: values[5]) else { return false }

        let facts = TitleBar.WindowFacts(
            role: values[0] as? String,
            subrole: values[1] as? String,
            modal: (values[2] as? Bool) == true,
            parentIsApp: parent.map { CFEqual($0, root) } ?? true,
            hasOpenSheet: (values[11] as? [AnyObject])?.isEmpty == false,
            fullScreen: fullScreen,
            positionSettable: fullScreen || window.settable(kAXPositionAttribute),
            sizeSettable: fullScreen || window.settable(kAXSizeAttribute),
            hasCloseButton: closeButton != nil,
            hasResizeOrMinimizeButton: minimizeButton != nil || zoomButton != nil || fullScreenButton != nil,
            frame: wf
        )
        guard TitleBar.isEligibleWindow(facts) else { return false }
        guard TitleBar.isInTopBand(point, of: wf) else { return false }

        var buttonFrames: [CGRect] = []
        if let button = closeButton ?? zoomButton ?? minimizeButton ?? fullScreenButton, CACurrentMediaTime() < deadline {
            AXUIElementSetMessagingTimeout(button, timeout)
            if let bf = button.frame { buttonFrames.append(bf) }
        }
        let chromeHeight = TitleBar.chromeHeight(windowMinY: wf.minY, buttonFrames: buttonFrames)
        let depth = point.y - wf.minY
        if TitleBar.isInTopSection(depth: depth, chromeHeight: chromeHeight) { return true }

        guard let children = window.value(kAXChildrenAttribute) as? [AXUIElement] else { return false }
        for part in children {
            guard CACurrentMediaTime() < deadline else { return false }
            AXUIElementSetMessagingTimeout(part, timeout)
            if part.string(kAXRoleAttribute) == kAXToolbarRole,
               let pf = part.frame,
               TitleBar.isTopToolbar(toolbarFrame: pf, windowFrame: wf, containing: point) {
                return true
            }
        }
        return false
    }

    private static func findWindow(in root: AXUIElement, for target: Target, by deadline: Double) -> AXUIElement? {
        let candidates = root.value(kAXWindowsAttribute) as? [AXUIElement]
            ?? [kAXFocusedWindowAttribute, kAXMainWindowAttribute].compactMap { root.element($0, limit: timeout) }
        if let numbering = PrivateCalls.windowNumber {
            for candidate in candidates {
                guard CACurrentMediaTime() < deadline else { return nil }
                AXUIElementSetMessagingTimeout(candidate, timeout)
                var id = CGWindowID(0)
                if numbering(candidate, &id) == .success, id == target.number { return candidate }
            }
        }
        return candidates.first { candidate in
            guard CACurrentMediaTime() < deadline else { return false }
            AXUIElementSetMessagingTimeout(candidate, timeout)
            guard let wf = candidate.frame else { return false }
            return abs(wf.minX - target.frame.minX) <= 8 && abs(wf.minY - target.frame.minY) <= 8
                && abs(wf.width - target.frame.width) <= 8 && abs(wf.height - target.frame.height) <= 8
        }
    }

    private static func hasFullScreenWindow(in root: AXUIElement, for target: Target, by deadline: Double) -> Bool {
        var candidates: [AXUIElement] = [kAXMainWindowAttribute, kAXFocusedWindowAttribute].compactMap { root.element($0, limit: timeout) }
        if let list = root.value(kAXWindowsAttribute) as? [AXUIElement] { candidates += list }
        for candidate in candidates {
            guard CACurrentMediaTime() < deadline else { return false }
            AXUIElementSetMessagingTimeout(candidate, timeout)
            let subrole = candidate.string(kAXSubroleAttribute)
            let full = candidate.bool("AXFullScreen") == true || subrole == "AXFullScreenWindow"
            guard candidate.string(kAXRoleAttribute) == kAXWindowRole,
                  full,
                  TitleBar.isStandardOrFullScreenSubrole(subrole, fullScreen: true),
                  candidate.bool(kAXModalAttribute) != true else { continue }
            if let numbering = PrivateCalls.windowNumber {
                var id = CGWindowID(0)
                if numbering(candidate, &id) == .success, id == target.number { return true }
            }
            if let wf = candidate.frame, abs(wf.minX - target.frame.minX) <= 8, abs(wf.width - target.frame.width) <= 8 {
                return true
            }
        }
        return false
    }

    private static func asElement(_ ref: CFTypeRef?) -> AXUIElement? {
        guard let ref, CFGetTypeID(ref) == AXUIElementGetTypeID() else { return nil }
        return (ref as! AXUIElement)
    }

    private static func frame(position: CFTypeRef?, size: CFTypeRef?) -> CGRect? {
        var origin = CGPoint.zero, extent = CGSize.zero
        guard let position, let size,
              CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID(),
              AXValueGetValue(position as! AXValue, .cgPoint, &origin),
              AXValueGetValue(size as! AXValue, .cgSize, &extent) else { return nil }
        return CGRect(origin: origin, size: extent)
    }
}
