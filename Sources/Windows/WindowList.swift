import CoreGraphics
import Foundation

/// A window as the window server showed it at the start of a gesture.
struct Target {
    let app: pid_t
    let number: CGWindowID
    var frame: CGRect
    let fullScreen: Bool
    var followingEntry = false
    var followingFill = false
    var desktopFilled = false

    func fills(_ room: CGRect) -> Bool {
        !fullScreen && !room.isEmpty && abs(frame.minX - room.minX) <= 2 && abs(frame.maxX - room.maxX) <= 2
            && abs(frame.minY - room.minY) <= 2 && abs(frame.maxY - room.maxY) <= 2
    }

    /// An app may stack windows with identical bounds. A readable, different window number rules it out.
    func matches(number other: CGWindowID?, frame candidate: @autoclosure () -> CGRect?) -> Bool {
        if let other { return number == other }
        guard !followingEntry, !followingFill, let candidate = candidate() else { return false }
        return abs(frame.minX - candidate.minX) <= 8 && abs(frame.minY - candidate.minY) <= 8
            && abs(frame.width - candidate.width) <= 8 && abs(frame.height - candidate.height) <= 8
    }
}

/// A brief follow-up at the title-bar position that initiated a desktop fill or native entry.
struct SwipeContinuation {
    let window: Target
    let point: CGPoint
    let since: Double
    var fromFill = false

    func target(at start: CGPoint, now: Double, frontApp: pid_t?) -> Target? {
        guard (0...1.5).contains(now - since), hypot(start.x - point.x, start.y - point.y) <= 3,
              frontApp == window.app else { return nil }
        return Target(app: window.app, number: window.number, frame: window.frame, fullScreen: !fromFill, followingEntry: !fromFill, followingFill: fromFill)
    }

    enum Direction { case undecided, accept, pass }
    static func direction(_ travel: CGPoint, fromFill: Bool = false) -> Direction {
        switch SwipeMath.place(for: travel, current: nil) {
        case nil: return .undecided
        case .left, .right: return fromFill ? .pass : .accept
        case .fill: return fromFill ? .accept : .pass
        default: return .pass
        }
    }
}

/// The windows on screen, as the window server lists them, front to back. No app is asked anything.
enum WindowList {
    /// One window in the list.
    struct Entry {
        let layer: Int             // 0 for ordinary windows; menus, the Dock and floating panels lie on higher layers
        let app: pid_t             // the app it belongs to
        let owner: String          // the owning process's name, to filter out system UI windows
        let number: CGWindowID     // the window server's own number for it
        let frame: CGRect          // measured from the top left of the main screen
        let seen: Bool             // it is drawn at all: one that is fully see-through (alpha 0) is not
    }

    /// A window straddling screens belongs to the one containing more of it. Use the title-bar
    /// point for ties, a missing frame, or a window that just lost its display.
    static func display(for window: CGRect, at pointer: CGPoint, in screens: [CGRect]) -> Int? {
        var best = screens.firstIndex { $0.contains(pointer) }
        var largest: CGFloat = 0
        for (index, screen) in screens.enumerated() {
            let overlap = screen.intersection(window)
            guard !overlap.isEmpty else { continue }
            let area = overlap.width * overlap.height
            if area > largest || (area == largest && screen.contains(pointer)) {
                largest = area
                best = index
            }
        }
        return best
    }

    /// The windows on screen now, front to back, without the desktop's own.
    static func read() -> [Entry] {
        (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[CFString: Any]] ?? []).map {
            Entry(layer: $0[kCGWindowLayer] as? Int ?? 0, app: $0[kCGWindowOwnerPID] as? pid_t ?? 0,
                  owner: $0[kCGWindowOwnerName] as? String ?? "",
                  number: $0[kCGWindowNumber] as? CGWindowID ?? 0,
                  frame: ($0[kCGWindowBounds] as? NSDictionary).flatMap(CGRect.init(dictionaryRepresentation:)) ?? .zero, seen: ($0[kCGWindowAlpha] as? Double ?? 1) > 0)
        }
    }

    /// The numbers of `app`'s windows on screen now, from the window server; the app itself is asked nothing.
    static func numbers(onScreenFor app: pid_t) -> [CGWindowID] {
        read().compactMap { $0.app == app ? $0.number : nil }
    }

    /// Finds the frontmost snap candidate at the start of the gesture. Accessibility verifies the window afterward.
    static func target(at point: CGPoint, on screen: CGRect, fullScreen: Bool, in list: [Entry], ownApp: pid_t, cursorLevel: Int,
                       continuingFill: Target? = nil, hitTest: () -> CGWindowID? = { nil }) -> Target? {
        guard screen.contains(point) else { return nil }
        let windows = list.lazy.filter { $0.seen && $0.layer < cursorLevel }
        var covered = false
        let hit = windows.first { entry in
            guard entry.frame.contains(point) else { return false }
            if entry.layer == 0 { return true }
            // Notch's full-display selection owns the gesture while picking a capture region.
            // Its smaller transparent canvases and outlines can overlap an ordinary title bar.
            if entry.app == ownApp { return entry.frame == screen }
            guard entry.frame == screen else { return true }
            // The window server lists click-through canvases just like interactive overlays.
            // Only AppKit can confirm that the window underneath actually receives this hit.
            if !TitleBar.ignoredOwners.contains(entry.owner) { covered = true }
            return false
        }
        func tall(_ entry: Entry) -> Bool { entry.frame.height >= screen.height * 0.85 }
        if fullScreen {
            let main = windows.first {
                $0.app != ownApp && $0.layer == 0 && TitleBar.isCandidateWindow(frame: $0.frame, owner: $0.owner)
                    && tall($0) && $0.frame.intersects(screen) && point.x >= $0.frame.minX && point.x < $0.frame.maxX
            }
            guard let main, !covered || hitTest() == (hit?.number ?? main.number) else { return nil }
            // Some full-screen windows start just below the camera/menu-bar bezel. Others reveal a separate strip.
            let onBezel = point.y < main.frame.minY && main.frame.minY - screen.minY <= TitleBar.maxDepth
            if let hit, hit.number != main.number, !TitleBar.ignoredOwners.contains(hit.owner) {
                guard hit.app == main.app, hit.frame.isTitleStrip(of: main.frame),
                      TitleBar.isInTopBand(point, of: hit.frame) else { return nil }
            } else {
                guard onBezel || TitleBar.isInTopBand(point, of: main.frame) else { return nil }
                if let hit, hit.number != main.number, point.y - screen.minY > TitleBar.maxDepth { return nil }
            }
            return Target(app: main.app, number: main.number, frame: main.frame, fullScreen: true)
        }

        guard let hit, hit.app != ownApp, hit.layer == 0, TitleBar.isCandidateWindow(frame: hit.frame, owner: hit.owner) else { return nil }
        let outsideBar = !TitleBar.isInTopBand(point, of: hit.frame)
        if outsideBar, continuingFill?.app != hit.app || continuingFill?.number != hit.number { return nil }
        guard !covered || hitTest() == hit.number else { return nil }
        return Target(app: hit.app, number: hit.number, frame: hit.frame, fullScreen: false, followingFill: outsideBar)
    }
}
