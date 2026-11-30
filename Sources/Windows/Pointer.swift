import AppKit

/// A mouse-through overlay. All drawing is on the main thread and never takes focus from the window being snapped.
enum Pointer {
    private static var overlay: OutlinePanel?
    private static var generation = 0

    static func hide() {
        generation += 1
        overlay?.clear()
    }

    static func show(_ place: Place?, source: CGRect, at pointer: CGPoint) {
        guard Swipe.running else { return hide() }
        let display = Windows.displayBounds(at: pointer, fallback: source)
        let destination = frame(for: place, source: source, display: display)
        draw(destination, from: nil, on: display.screen, color: place?.color ?? .white)
    }

    static func finish(_ place: Place?, source: CGRect, display: (screen: CGRect, room: CGRect)) {
        guard Swipe.running, let place, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return hide() }
        let destination = frame(for: place, source: source, display: display)
        draw(destination, from: source, on: display.screen, color: place.color)
    }

    private static func frame(for place: Place?, source: CGRect, display: (screen: CGRect, room: CGRect)) -> CGRect {
        switch place {
        case nil, .close: return source
        case .full: return display.screen
        case let place?: return place.frame(in: display.room)
        }
    }

    private static func draw(_ destination: CGRect, from source: CGRect?, on display: CGRect, color: NSColor) {
        guard let main = NSScreen.screens.first else { return hide() }
        // Only allocate backing for the visible part of this outline or its brief movement.
        let end = destination.intersection(display)
        guard end.width > 4, end.height > 4, !end.isNull else { return hide() }
        let start = source?.intersection(display)
        let travel = start.flatMap { $0.width > 4 && $0.height > 4 && !$0.isNull ? $0 : nil }
        let bounds = travel.map { $0.union(end) } ?? end
        let panel = overlay ?? OutlinePanel()
        overlay = panel
        generation += 1
        let current = generation
        let cocoa = CGRect(x: bounds.minX, y: main.frame.maxY - bounds.maxY, width: bounds.width, height: bounds.height)
        func local(_ rect: CGRect) -> CGRect {
            CGRect(x: rect.minX - bounds.minX, y: bounds.maxY - rect.maxY, width: rect.width, height: rect.height)
        }
        panel.draw(in: cocoa, end: local(end), start: travel.map(local), color: color, settling: source != nil)
        if source != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + SnapAppearance.settleDuration) {
                if generation == current { hide() }
            }
        }
    }

    private final class OutlinePanel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
        private let edge = CAShapeLayer()
        private let keyline = CAShapeLayer()

        init() {
            super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
            isOpaque = false
            backgroundColor = .clear
            hasShadow = false
            hidesOnDeactivate = false
            ignoresMouseEvents = true
            animationBehavior = .none
            level = .floating
            collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
            let view = NSView()
            view.wantsLayer = true
            contentView = view
            keyline.strokeColor = NSColor.black.withAlphaComponent(0.55).cgColor
            keyline.lineWidth = SnapAppearance.lineWidth + 1.5
            keyline.fillColor = nil
            edge.lineWidth = SnapAppearance.lineWidth
            edge.fillColor = NSColor.white.withAlphaComponent(SnapAppearance.fillOpacity).cgColor
            for shape in [keyline, edge] {
                shape.lineDashPattern = SnapAppearance.dash.map { NSNumber(value: Double($0)) }
                view.layer?.addSublayer(shape)
            }
        }

        func draw(in frame: CGRect, end: CGRect, start: CGRect?, color: NSColor, settling: Bool) {
            func path(_ rect: CGRect) -> CGPath {
                let inset = rect.insetBy(dx: keyline.lineWidth / 2, dy: keyline.lineWidth / 2)
                let radius = min(SnapAppearance.radius, inset.width / 2, inset.height / 2)
                return CGPath(roundedRect: inset, cornerWidth: radius, cornerHeight: radius, transform: nil)
            }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            if self.frame != frame { setFrame(frame, display: false) }
            let finalPath = path(end)
            let initialPath = start.flatMap { $0 == end ? nil : path($0) }
            edge.strokeColor = color.cgColor
            for shape in [keyline, edge] {
                shape.removeAllAnimations()
                shape.contentsScale = backingScaleFactor
                shape.frame = CGRect(origin: .zero, size: frame.size)
                shape.path = finalPath
                shape.opacity = settling ? 0 : 1
                if settling {
                    if let initialPath {
                        let move = CABasicAnimation(keyPath: "path")
                        move.fromValue = initialPath
                        move.toValue = finalPath
                        move.duration = SnapAppearance.settleDuration
                        move.timingFunction = CAMediaTimingFunction(name: .easeOut)
                        shape.add(move, forKey: "settle")
                    }
                    let fade = CAKeyframeAnimation(keyPath: "opacity")
                    fade.values = [1, 1, 0]
                    fade.keyTimes = [0, 0.55, 1]
                    fade.duration = SnapAppearance.settleDuration
                    shape.add(fade, forKey: "release")
                }
            }
            if !isVisible { orderFrontRegardless() }
            CATransaction.commit()
        }

        func clear() {
            orderOut(nil)
            edge.removeAllAnimations()
            keyline.removeAllAnimations()
        }
    }
}
