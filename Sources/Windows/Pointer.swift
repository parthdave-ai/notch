import AppKit

/// The miniature layout at the pointer during a swipe and the corner marks at its destination.
enum Pointer {
    private final class PreviewPanel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }

    private static let size = CGSize(width: 64, height: 64)
    private static let panel: NSPanel = {
        let panel = PreviewPanel(floating: CGRect(origin: .zero, size: size), level: NSWindow.Level(NSWindow.Level.screenSaver.rawValue + 3))
        panel.ignoresMouseEvents = true
        panel.animationBehavior = .none
        panel.contentView = SwipePreview(frame: CGRect(origin: .zero, size: size))
        return panel
    }()
    private static var cursorHidden = false   // the real pointer is hidden right now

    // Each corner gets a tiny reusable surface, even when a window fills an entire Retina display.
    private static let corners = [CGPoint(x: 1, y: 1), CGPoint(x: -1, y: 1),
                                  CGPoint(x: 1, y: -1), CGPoint(x: -1, y: -1)].map(Corner.init)
    private static var landingTurn = 0, previewTurn = 0

    /// Shows the four brackets inside an actual, verified window frame in Quartz coordinates.
    static func land(in window: CGRect, color: NSColor = .white) {
        guard Swipe.running, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              window.width >= Corner.side * 2, window.height >= Corner.side * 2,
              let main = NSScreen.screens.first else { return }
        let frame = CGRect(x: window.minX, y: main.frame.maxY - window.maxY, width: window.width, height: window.height)
        landingTurn += 1
        let turn = landingTurn
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock {
            DispatchQueue.main.async {
                if turn == landingTurn { corners.forEach { $0.panel.orderOut(nil) } }
            }
        }
        for corner in corners { corner.show(in: frame, color: color) }
        CATransaction.commit()
    }

    private final class Corner {
        static let side: CGFloat = 26
        let panel: PreviewPanel
        private let interior: CGPoint
        private let mark = CALayer()
        private let stroke = CAShapeLayer()
        private let animation: CAAnimationGroup

        init(_ interior: CGPoint) {
            self.interior = interior
            let bounds = CGRect(x: 0, y: 0, width: Self.side, height: Self.side)
            panel = PreviewPanel(floating: bounds, level: .floating)
            panel.ignoresMouseEvents = true
            panel.animationBehavior = .none
            let view = NSView(frame: bounds)
            view.wantsLayer = true
            panel.contentView = view

            let tip = CGPoint(x: interior.x > 0 ? 6 : Self.side - 6, y: interior.y > 0 ? 6 : Self.side - 6)
            let path = CGMutablePath()
            path.move(to: CGPoint(x: tip.x + 14 * interior.x, y: tip.y))
            path.addLine(to: tip)
            path.addLine(to: CGPoint(x: tip.x, y: tip.y + 14 * interior.y))
            mark.frame = bounds
            mark.opacity = 0
            // A dark keyline keeps a white bracket visible against light window content.
            let ink = CAShapeLayer()
            ink.frame = bounds
            ink.path = path
            ink.fillColor = nil
            ink.strokeColor = NSColor.black.withAlphaComponent(0.75).cgColor
            ink.lineWidth = 3.5
            stroke.frame = bounds
            stroke.path = path
            stroke.fillColor = nil
            stroke.lineWidth = 1.5
            mark.addSublayer(ink)
            mark.addSublayer(stroke)
            view.layer?.addSublayer(mark)

            let slide = CABasicAnimation(keyPath: "transform")
            slide.fromValue = CATransform3DMakeTranslation(-4 * interior.x, -4 * interior.y, 0)
            slide.toValue = CATransform3DIdentity
            slide.duration = 0.075
            slide.timingFunction = CAMediaTimingFunction(name: .easeOut)
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = [1, 1, 0]
            fade.keyTimes = [0, 0.45, 1]
            fade.duration = 0.12
            animation = CAAnimationGroup()
            animation.animations = [slide, fade]
            animation.duration = fade.duration
        }

        func show(in frame: CGRect, color: NSColor) {
            let x = interior.x > 0 ? frame.minX : frame.maxX - Self.side
            let y = interior.y > 0 ? frame.minY : frame.maxY - Self.side
            panel.setFrameOrigin(CGPoint(x: x, y: y))
            stroke.strokeColor = color.cgColor
            for layer in mark.sublayers ?? [] { layer.contentsScale = panel.backingScaleFactor }
            panel.orderFrontRegardless()
            mark.add(animation, forKey: "landing")
        }
    }

    /// `state` nil removes the picture; `.some(nil)` shows it with nothing lit; `.some(place)` lights that place.
    /// `pointer` (measured from the top left of the main screen) is where to put it; nil leaves it where it is.
    static func show(_ state: Place??, at pointer: CGPoint?) {
        previewTurn += 1
        guard let state, Swipe.running else {
            restoreCursor()
            (panel.contentView as? SwipePreview)?.endLift()
            panel.orderOut(nil)
            return
        }
        let entering = !cursorHidden
        guard let preview = panel.contentView as? SwipePreview, let layer = preview.layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if entering {
            layer.removeAnimation(forKey: "badge")
            layer.opacity = 1
        }
        preview.tile.place = state
        if let pointer, let main = NSScreen.screens.first {
            let point = CGPoint(x: pointer.x, y: main.frame.maxY - pointer.y)
            let screen = NSScreen.screens.first { $0.frame.contains(point) } ?? main
            let origin = CGPoint(x: min(max(point.x - size.width / 2, screen.frame.minX), screen.frame.maxX - size.width),
                                 y: min(max(point.y - size.height / 2, screen.frame.minY), screen.frame.maxY - size.height))
            panel.setFrameOrigin(origin)
            preview.position(at: CGPoint(x: point.x - origin.x, y: point.y - origin.y), scale: panel.backingScaleFactor)
        }
        panel.orderFrontRegardless()
        if entering {
            if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                preview.lift()
            }
            background
            CGDisplayHideCursor(CGMainDisplayID())
            cursorHidden = true
        }
        CATransaction.commit()
    }

    /// Hand back the cursor immediately. Actions that leave the desktop finish their colored badge at the swipe origin.
    static func finish(_ place: Place?) {
        guard cursorHidden, Swipe.running, let place, place == .minimize || place.whole,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              let preview = panel.contentView as? SwipePreview, let layer = preview.layer else {
            return show(nil, at: nil)
        }
        restoreCursor()
        previewTurn += 1
        let turn = previewTurn
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        preview.endLift()
        layer.opacity = 0
        CATransaction.setCompletionBlock {
            DispatchQueue.main.async { if turn == previewTurn { panel.orderOut(nil) } }
        }
        let endScale: CGFloat = place == .full ? 1.08 : 0.72
        let shrink = CABasicAnimation(keyPath: "transform.scale")
        shrink.fromValue = 1
        shrink.toValue = endScale
        layer.add(motion(shrink, opacity: (1, 0), duration: 0.10), forKey: "badge")
        CATransaction.commit()
    }

    private static func restoreCursor() {
        if cursorHidden { CGDisplayShowCursor(CGMainDisplayID()); cursorHidden = false }
    }

    private static func motion(_ movement: CABasicAnimation, opacity: (Float, Float), duration: CFTimeInterval) -> CAAnimationGroup {
        movement.duration = duration
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = opacity.0
        fade.toValue = opacity.1
        fade.duration = duration
        let group = CAAnimationGroup()
        group.animations = [movement, fade]
        group.duration = duration
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        return group
    }

    /// macOS only lets the app in front hide the pointer. This asks the window server to let Notch do it
    /// from behind. The call is not in Apple's published list, so it is looked up by name (`PrivateCalls`): if a
    /// future macOS drops it, nothing breaks, the arrow simply stays visible on top of the picture.
    private static let background: Void = {
        guard let connection = PrivateCalls.connection, let setter = PrivateCalls.setConnectionProperty else { return }
        let id = connection()
        _ = setter(id, id, "SetsCursorInBackground" as CFString, kCFBooleanTrue)
    }()

    /// The arrow, tile and four bracket strokes share one mouse-through panel for the entire gesture.
    private final class SwipePreview: NSView {
        let tile = PointerTile(frame: CGRect(x: 0, y: 0, width: 40, height: 28))
        private let arrow = CAShapeLayer()
        private let brackets = [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 0),
                                CGPoint(x: 0, y: 1), CGPoint(x: 1, y: 1)].map { corner in
            let layer = CAShapeLayer()
            let tip = CGPoint(x: 1 + corner.x * 6, y: 1 + corner.y * 6)
            let path = CGMutablePath()
            path.move(to: CGPoint(x: 8 - tip.x, y: tip.y))
            path.addLine(to: tip)
            path.addLine(to: CGPoint(x: tip.x, y: 8 - tip.y))
            layer.bounds = CGRect(x: 0, y: 0, width: 8, height: 8)
            layer.anchorPoint = CGPoint(x: tip.x / 8, y: tip.y / 8)
            layer.path = path
            layer.fillColor = nil
            layer.strokeColor = NSColor.white.cgColor
            layer.lineWidth = 1.5
            layer.lineJoin = .round
            layer.zPosition = 1
            return (corner, layer)
        }
        private var tip = CGPoint.zero

        override init(frame: CGRect) {
            super.init(frame: frame)
            wantsLayer = true
            tile.wantsLayer = true
            addSubview(tile)
            for (_, bracket) in brackets { layer?.addSublayer(bracket) }
            arrow.opacity = 0
            arrow.zPosition = 2
            layer?.addSublayer(arrow)
        }
        required init?(coder: NSCoder) { nil }

        func position(at point: CGPoint, scale: CGFloat) {
            tip = point
            let size = tile.frame.size
            let x = min(max(point.x - size.width / 2, 0), bounds.width - size.width)
            let above = point.y + 1
            let y = above + size.height <= bounds.height ? above : max(0, point.y - size.height - 1)
            tile.setFrameOrigin(CGPoint(x: x, y: y))
            let bezel = tile.frame.insetBy(dx: 2, dy: 2)
            for (corner, bracket) in brackets {
                bracket.position = CGPoint(x: bezel.minX + corner.x * bezel.width, y: bezel.minY + corner.y * bezel.height)
                bracket.contentsScale = scale
            }
            arrow.position = point
            if arrow.bounds.isEmpty || arrow.contentsScale != scale {
                configureArrow(scale: scale)
            }
        }

        private func configureArrow(scale: CGFloat) {
            arrow.contentsScale = scale
            let cursor = NSCursor.arrow
            let image = cursor.image
            if image.size.width > 0, image.size.height > 0, let contents = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                arrow.bounds = CGRect(origin: .zero, size: image.size)
                arrow.anchorPoint = CGPoint(x: cursor.hotSpot.x / image.size.width, y: 1 - cursor.hotSpot.y / image.size.height)
                arrow.path = nil
                arrow.contents = contents
            } else {
                // Some system cursors expose no bitmap. Keep the transition anchored to the same tip.
                let path = CGMutablePath()
                path.addLines(between: [CGPoint(x: 1, y: 19), CGPoint(x: 1, y: 4), CGPoint(x: 5, y: 8),
                                         CGPoint(x: 8, y: 1), CGPoint(x: 11, y: 2), CGPoint(x: 8, y: 9), CGPoint(x: 14, y: 9)])
                path.closeSubpath()
                arrow.bounds = CGRect(x: 0, y: 0, width: 15, height: 20)
                arrow.anchorPoint = CGPoint(x: 1.0 / 15, y: 19.0 / 20)
                arrow.contents = nil
                arrow.path = path
                arrow.fillColor = NSColor.black.cgColor
                arrow.strokeColor = NSColor.white.cgColor
                arrow.lineJoin = .round
            }
        }

        func lift() {
            let duration = 0.19
            let rise = CABasicAnimation(keyPath: "transform")
            let offset = CATransform3DMakeTranslation(tip.x - tile.frame.midX, tip.y - tile.frame.midY, 0)
            rise.fromValue = CATransform3DScale(offset, 0.68, 0.68, 1)
            rise.toValue = CATransform3DIdentity
            tile.layer?.add(motion(rise, opacity: (0, 1), duration: duration), forKey: "lift")
            for (_, bracket) in brackets {
                let spread = CABasicAnimation(keyPath: "position")
                spread.fromValue = tip
                spread.toValue = bracket.position
                bracket.add(motion(spread, opacity: (0, 1), duration: duration), forKey: "lift")
            }
            let recede = CABasicAnimation(keyPath: "transform.scale")
            recede.fromValue = 1
            recede.toValue = 0.72
            arrow.add(motion(recede, opacity: (1, 0), duration: duration * 0.62), forKey: "lift")
        }

        func endLift() {
            tile.layer?.removeAnimation(forKey: "lift")
            arrow.removeAnimation(forKey: "lift")
            for (_, bracket) in brackets { bracket.removeAnimation(forKey: "lift") }
        }
    }

    private final class PointerTile: NSView {
        var place: Place? { didSet { needsDisplay = true } }
        override var isFlipped: Bool { true }   // measured from the top left, like `Place.unit`

        override func draw(_ dirtyRect: NSRect) {
            NSColor.clear.setFill()
            dirtyRect.fill(using: .copy)
            let bezel = NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 2), xRadius: 5, yRadius: 5)
            NSColor(white: 0.065, alpha: 0.97).setFill()
            bezel.fill()
            NSColor(white: 0.68, alpha: 1).setStroke()
            bezel.lineWidth = 1
            bezel.stroke()

            let screen = bounds.insetBy(dx: 6, dy: 6)
            if place == nil || (place != .minimize && place?.whole == false) {
                let grid = NSBezierPath()
                grid.move(to: CGPoint(x: screen.midX, y: screen.minY))
                grid.line(to: CGPoint(x: screen.midX, y: screen.maxY))
                grid.move(to: CGPoint(x: screen.minX, y: screen.midY))
                grid.line(to: CGPoint(x: screen.maxX, y: screen.midY))
                NSColor.darkGray.setStroke()
                grid.lineWidth = 0.75
                grid.stroke()
            }
            guard let place else { return }
            let unit = place.unit
            let target = CGRect(x: screen.minX + unit.minX * screen.width, y: screen.minY + unit.minY * screen.height,
                                width: unit.width * screen.width, height: unit.height * screen.height)
            let color = place.color
            color.withAlphaComponent(0.24).setFill()
            NSBezierPath(roundedRect: target, xRadius: 1.5, yRadius: 1.5).fill()
            let glyph = NSBezierPath()
            if place == .close {
                let x = target.midX, y = target.midY
                glyph.move(to: CGPoint(x: x - 3.5, y: y - 3.5)); glyph.line(to: CGPoint(x: x + 3.5, y: y + 3.5))
                glyph.move(to: CGPoint(x: x + 3.5, y: y - 3.5)); glyph.line(to: CGPoint(x: x - 3.5, y: y + 3.5))
            } else if place == .minimize {
                glyph.move(to: CGPoint(x: target.minX, y: target.midY)); glyph.line(to: CGPoint(x: target.maxX, y: target.midY))
            } else {
                let leg = min(4, target.height / 3)
                for x in [target.minX, target.maxX] {
                    for y in [target.minY, target.maxY] {
                        glyph.move(to: CGPoint(x: x + (x == target.minX ? leg : -leg), y: y))
                        glyph.line(to: CGPoint(x: x, y: y))
                        glyph.line(to: CGPoint(x: x, y: y + (y == target.minY ? leg : -leg)))
                    }
                }
            }
            color.setStroke()
            glyph.lineWidth = 1.5
            glyph.stroke()
        }
    }
}
