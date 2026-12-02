import AppKit

/// Four mouse-through strips outline the window without covering a video underneath.
enum Pointer {
    private static var panels: [OutlinePanel] = []
    private static var movement: Timer?
    private static var generation = 0

    static func hide() {
        generation += 1
        movement?.invalidate()
        movement = nil
        for panel in panels { panel.orderOut(nil) }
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
        func clipped(_ rect: CGRect) -> CGRect? {
            let part = rect.intersection(display)
            guard !part.isNull, part.width > 4, part.height > 4 else { return nil }
            return CGRect(x: part.minX, y: main.frame.maxY - part.maxY, width: part.width, height: part.height)
        }
        guard let end = clipped(destination) else { return hide() }
        movement?.invalidate()
        movement = nil
        generation += 1
        if panels.isEmpty { panels = SnapEdge.allCases.map(OutlinePanel.init) }
        let start = source.flatMap(clipped) ?? end
        let settling = source != nil
        for panel in panels {
            panel.appearance(color: color, settling: settling)
            panel.outline(start)
        }
        guard settling else { return }
        let current = generation
        let duration = SnapAppearance.settleDuration
        if start != end {
            // The backing for each edge stays narrow at every instant, even when it crosses displays or
            // travels from one half to the other. A fresh gesture cancels this short animation immediately.
            let began = CACurrentMediaTime()
            let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { timer in
                guard generation == current else { timer.invalidate(); return }
                let t = min(1, (CACurrentMediaTime() - began) / duration)
                let remaining = CGFloat((1 - t) * (1 - t) * (1 - t))
                let frame = CGRect(x: end.minX + (start.minX - end.minX) * remaining,
                                   y: end.minY + (start.minY - end.minY) * remaining,
                                   width: end.width + (start.width - end.width) * remaining,
                                   height: end.height + (start.height - end.height) * remaining)
                for panel in panels { panel.outline(frame) }
                if t == 1 { timer.invalidate() }
            }
            movement = timer
            RunLoop.main.add(timer, forMode: .common)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) {
            if generation == current { hide() }
        }
    }

    private final class OutlinePanel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
        private let side: SnapEdge
        private let edge = CAShapeLayer()
        private let keyline = CAShapeLayer()
        private var lastLocalRect: CGRect?

        init(_ side: SnapEdge) {
            self.side = side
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
            view.layer?.masksToBounds = true
            contentView = view
            keyline.strokeColor = NSColor.black.withAlphaComponent(0.55).cgColor
            keyline.lineWidth = SnapAppearance.lineWidth + 1.5
            edge.lineWidth = SnapAppearance.lineWidth
            for shape in [keyline, edge] {
                shape.fillColor = nil
                shape.masksToBounds = true
                shape.lineDashPattern = SnapAppearance.dash.map { NSNumber(value: Double($0)) }
                view.layer?.addSublayer(shape)
            }
        }

        func appearance(color: NSColor, settling: Bool) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            edge.strokeColor = color.cgColor
            for shape in [keyline, edge] {
                shape.removeAllAnimations()
                shape.opacity = settling ? 0 : 1
                if settling {
                    let fade = CAKeyframeAnimation(keyPath: "opacity")
                    fade.values = [1, 1, 0]
                    fade.keyTimes = [0, 0.55, 1]
                    fade.duration = SnapAppearance.settleDuration
                    shape.add(fade, forKey: "release")
                }
            }
            CATransaction.commit()
        }

        func outline(_ rect: CGRect) {
            let strip = side.frame(in: rect)
            guard !strip.isEmpty else {
                if isVisible { orderOut(nil) }
                return
            }
            if frame != strip { setFrame(strip, display: false) }
            // Each strip clips the same path, so the dashes and rounded corners meet at each seam.
            let local = rect.offsetBy(dx: -strip.minX, dy: -strip.minY)
            if local != lastLocalRect || edge.contentsScale != backingScaleFactor {
                lastLocalRect = local
                let inset = local.insetBy(dx: keyline.lineWidth / 2, dy: keyline.lineWidth / 2)
                let radius = min(SnapAppearance.radius, inset.width / 2, inset.height / 2)
                let path = CGPath(roundedRect: inset, cornerWidth: radius, cornerHeight: radius, transform: nil)
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                for shape in [keyline, edge] {
                    shape.contentsScale = backingScaleFactor
                    shape.frame = CGRect(origin: .zero, size: strip.size)
                    shape.path = path
                }
                CATransaction.commit()
            }
            if !isVisible { orderFrontRegardless() }
        }
    }
}
