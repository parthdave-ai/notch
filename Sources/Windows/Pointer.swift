import AppKit

/// The small picture of the screen that stands in for the pointer during a swipe: a black tile with a
/// white edge, and the part of the screen the window will take in solid white.
enum Pointer {
    private final class PreviewPanel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }

    private static let size = CGSize(width: 26, height: 17)
    private static let panel: NSPanel = {
        let panel = PreviewPanel(floating: CGRect(origin: .zero, size: size), level: NSWindow.Level(NSWindow.Level.screenSaver.rawValue + 3))
        panel.ignoresMouseEvents = true
        panel.contentView = PointerTile(frame: CGRect(origin: .zero, size: size))
        return panel
    }()
    private static var cursorHidden = false   // the real pointer is hidden right now

    // Reuse a single narrow panel. Core Animation grows and fades the line without per-frame app work.
    private static let seamLine: CALayer = {
        let line = CALayer()
        line.backgroundColor = .white
        line.opacity = 0
        return line
    }()
    private static let seamPanel: NSPanel = {
        let panel = PreviewPanel(floating: CGRect(x: 0, y: 0, width: 1, height: 1), level: .floating)
        panel.ignoresMouseEvents = true
        panel.animationBehavior = .none
        let view = NSView(frame: panel.contentView?.bounds ?? .zero)
        view.wantsLayer = true
        view.layer?.addSublayer(seamLine)
        panel.contentView = view
        return panel
    }()
    private static let seamAnimation: CAAnimationGroup = {
        let grow = CABasicAnimation(keyPath: "transform.scale.y")
        grow.fromValue = 0.02
        grow.toValue = 1
        grow.duration = 0.045
        grow.timingFunction = CAMediaTimingFunction(name: .easeOut)
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [1, 1, 0]
        fade.keyTimes = [0, 0.5, 1]
        fade.duration = 0.09
        let group = CAAnimationGroup()
        group.animations = [grow, fade]
        group.duration = fade.duration
        return group
    }()
    private static var seamTurn = 0

    /// Marks the shared edge after a half-screen placement. Called on the main thread with the desktop's Quartz bounds.
    static func showSeam(in room: CGRect) {
        guard Swipe.running, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              !room.isEmpty, let main = NSScreen.screens.first else { return }
        let frame = CGRect(x: room.midX.rounded(), y: main.frame.maxY - room.maxY, width: 1, height: room.height)
        seamPanel.setFrame(frame, display: false)
        seamTurn += 1
        let turn = seamTurn
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        seamLine.frame = CGRect(x: 0, y: 0, width: 1 / seamPanel.backingScaleFactor, height: frame.height)
        CATransaction.setCompletionBlock {
            DispatchQueue.main.async {
                if turn == seamTurn { seamPanel.orderOut(nil) }
            }
        }
        seamPanel.orderFrontRegardless()
        seamLine.add(seamAnimation, forKey: "snap")
        CATransaction.commit()
    }

    /// `state` nil removes the picture; `.some(nil)` shows it with nothing lit; `.some(place)` lights that place.
    /// `pointer` (measured from the top left of the main screen) is where to put it; nil leaves it where it is.
    static func show(_ state: Place??, at pointer: CGPoint?) {
        guard let state, Swipe.running else {   // switched off in the meantime: nothing new goes up
            panel.orderOut(nil)
            if cursorHidden { CGDisplayShowCursor(CGMainDisplayID()); cursorHidden = false }
            return
        }
        (panel.contentView as? PointerTile)?.place = state
        // AppKit measures from the bottom of the main screen. With no screen at all, the picture stays where it is.
        if let pointer, let main = NSScreen.screens.first {
            panel.setFrameOrigin(CGPoint(x: pointer.x - size.width / 2, y: main.frame.height - pointer.y - size.height / 2))
        }
        panel.orderFrontRegardless()
        if !cursorHidden { background; CGDisplayHideCursor(CGMainDisplayID()); cursorHidden = true }
    }

    /// macOS only lets the app in front hide the pointer. This asks the window server to let Notch do it
    /// from behind. The call is not in Apple's published list, so it is looked up by name (`PrivateCalls`): if a
    /// future macOS drops it, nothing breaks, the arrow simply stays visible on top of the picture.
    private static let background: Void = {
        guard let connection = PrivateCalls.connection, let setter = PrivateCalls.setConnectionProperty else { return }
        let id = connection()
        _ = setter(id, id, "SetsCursorInBackground" as CFString, kCFBooleanTrue)
    }()

    private final class PointerTile: NSView {
        var place: Place? { didSet { needsDisplay = true } }
        override var isFlipped: Bool { true }   // measured from the top left, like `Place.unit`

        override func draw(_: NSRect) {
            NSColor.black.setFill()
            bounds.fill()
            NSColor.white.setFill()
            bounds.frame(withWidth: 1.5)
            guard let place else { return }
            place.color.setFill()
            if place.whole { return bounds.fill() }
            let unit = place.unit, inside = bounds.insetBy(dx: 1.5, dy: 1.5)
            backingAlignedRect(CGRect(x: inside.minX + unit.minX * inside.width, y: inside.minY + unit.minY * inside.height,
                                      width: unit.width * inside.width, height: unit.height * inside.height), options: .alignAllEdgesNearest).fill()
        }
    }
}
