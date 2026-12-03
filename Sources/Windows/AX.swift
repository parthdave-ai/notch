import ApplicationServices
import QuartzCore

/// Questions to another app through Accessibility.
/// The caller gives every element its time limit before asking it anything.
extension AXUIElement {
    var windowNumber: CGWindowID? {
        guard let numbering = PrivateCalls.windowNumber else { return nil }
        var id = CGWindowID(0)
        return numbering(self, &id) == .success && id != kCGNullWindowID ? id : nil
    }

    /// The value of `name`, or nil if the app did not give one.
    func value(_ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        _ = AXUIElementCopyAttributeValue(self, name as CFString, &value)
        return value
    }

    /// The values of `names`, in one question; nil in place of each the app did not give.
    func values(_ names: [String]) -> [CFTypeRef?] {
        var list: CFArray?
        let error = AXUIElementCopyMultipleAttributeValues(self, names as CFArray, [], &list)
        guard error == .success, let got = list as? [AnyObject], got.count == names.count else { return names.map { _ in nil } }
        return got.map { item in
            // A value the app could not give comes back as its error code, wrapped.
            guard CFGetTypeID(item) == AXValueGetTypeID(), AXValueGetType(item as! AXValue) == .axError else { return item }
            return nil
        }
    }

    func bool(_ name: String) -> Bool? { value(name) as? Bool }
    func string(_ name: String) -> String? { value(name) as? String }

    /// The element `name` points to (a window, a button), given the time limit `limit`.
    func element(_ name: String, limit: Float) -> AXUIElement? {
        guard let value = value(name), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        let element = value as! AXUIElement
        AXUIElementSetMessagingTimeout(element, limit)
        return element
    }

    func set(_ name: String, _ value: CFTypeRef) -> AXError { AXUIElementSetAttributeValue(self, name as CFString, value) }

    /// Whether the app lets `name` be changed; false if it did not say.
    func settable(_ name: String) -> Bool {
        var settable: DarwinBoolean = false
        _ = AXUIElementIsAttributeSettable(self, name as CFString, &settable)
        return settable.boolValue
    }

    /// Where it is and how big, measured from the top left of the main screen, in one question. Nil if the app did not say.
    var frame: CGRect? {
        let got = values([kAXPositionAttribute, kAXSizeAttribute])
        var origin = CGPoint.zero, size = CGSize.zero
        guard let at = got[0], let extent = got[1], CFGetTypeID(at) == AXValueGetTypeID(), CFGetTypeID(extent) == AXValueGetTypeID(),
              AXValueGetValue(at as! AXValue, .cgPoint, &origin), AXValueGetValue(extent as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: origin, size: size)
    }

}

extension Target {
    /// Both hit-testing and the eventual action must resolve the same window. Some apps
    /// expose only their main or focused window, particularly during a Space transition.
    func window(in app: AXUIElement, among candidates: [AXUIElement], limit: Float, by deadline: Double = .infinity) -> AXUIElement? {
        if let match = window(in: candidates, limit: limit, by: deadline) { return match }
        guard (candidates.isEmpty || fullScreen), CACurrentMediaTime() < deadline else { return nil }
        let front = app.values([kAXMainWindowAttribute, kAXFocusedWindowAttribute]).compactMap { value -> AXUIElement? in
            guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
            return (value as! AXUIElement)
        }
        return window(in: front, limit: limit, by: deadline)
    }

    /// Prefer an exact WindowServer ID. With an unavailable ID, only an unambiguous frame match is usable.
    func window(in candidates: [AXUIElement], limit: Float, by deadline: Double = .infinity) -> AXUIElement? {
        var fallback: AXUIElement?
        var ambiguous = false
        for candidate in candidates {
            guard CACurrentMediaTime() < deadline else { return nil }
            AXUIElementSetMessagingTimeout(candidate, limit)
            if let id = candidate.windowNumber {
                if id == number { return candidate }
            } else if matches(number: nil, frame: candidate.frame) {
                if let fallback, !CFEqual(fallback, candidate) { ambiguous = true }
                else { fallback = candidate }
            }
        }
        return ambiguous ? nil : fallback
    }
}
