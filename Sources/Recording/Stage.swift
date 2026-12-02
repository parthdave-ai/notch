import AppKit

/// Recording overlays are separate windows so the desktop underneath can still handle input.
@MainActor final class Stage {
    private let area: CGRect   // the recorded rectangle in AppKit screen coordinates
    private var cameraPanel: NSPanel?
    private var marks: NSPanel?
    private var activeMarks: [CALayer: CGPoint] = [:]   // screen positions stay fixed when the marker window moves
    private var tile: CameraTile? { cameraPanel?.contentView as? CameraTile }

    init(over region: Region) {
        let screen = region.screen.frame, box = region.rect
        area = CGRect(x: screen.minX + box.minX, y: screen.maxY - box.maxY, width: box.width, height: box.height)
    }

    /// ScreenCaptureKit includes only the enabled overlays. The resize handle belongs to the controls.
    var captureWindowNumbers: [Int] { [cameraPanel, marks].compactMap { $0?.windowNumber } }

    var camera: Bool {
        get { cameraPanel != nil }
        set {
            guard newValue != camera else { return }
            if newValue {
                let panel = NSPanel(floating: .zero, level: .stage)
                let tile = CameraTile(in: area)
                cameraPanel = panel
                panel.contentView = tile
                tile.placeAtCorner()
                panel.orderFrontRegardless()
            } else {
                tile?.stop()
                cameraPanel?.close()
                cameraPanel = nil
            }
        }
    }

    var clicks: Bool {
        get { marks != nil }
        set {
            guard newValue != clicks else { return }
            if newValue {
                let panel = NSPanel(floating: idleMarkFrame, level: .stage)
                panel.ignoresMouseEvents = true   // including while an opaque click mark is under the pointer
                panel.contentView?.wantsLayer = true
                marks = panel
                panel.orderFrontRegardless()
            } else {
                activeMarks.removeAll()
                marks?.close()
                marks = nil
            }
        }
    }

    func reshape(_ shape: Int) { tile?.reshape(shape) }

    func close() {
        camera = false
        clicks = false
    }

    // ScreenCaptureKit needs an on-screen window ID before capture begins. Only click effects
    // need a backing surface; a full-display layer would cost WindowServer even with no marks.
    private var idleMarkFrame: CGRect {
        CGRect(origin: area.origin, size: CGSize(width: min(area.width, 64), height: min(area.height, 64)))
    }

    private func placeMarks(in panel: NSPanel) {
        let frame = activeMarks.values.reduce(CGRect.null) { bounds, point in
            bounds.union(CGRect(x: point.x - 19, y: point.y - 19, width: 38, height: 38))
        }
        let visible = frame.isNull ? idleMarkFrame : frame.intersection(area)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if panel.frame != visible { panel.setFrame(visible, display: false) }
        for (layer, point) in activeMarks { layer.position = panel.convertPoint(fromScreen: point) }
        CATransaction.commit()
    }

    /// Draws a click mark at `place` on the screen, if that is inside the region: a square outline
    /// that grows from 10pt to 36pt and fades, in 0.4 s. With Reduce Motion on, it does not grow: it only fades, at 36pt.
    func mark(at place: CGPoint) {
        guard area.contains(place), let panel = marks, let layer = panel.contentView?.layer else { return }
        let mark = CALayer()
        mark.borderColor = .white
        mark.borderWidth = 1
        activeMarks[mark] = CGPoint(x: place.x.rounded(), y: place.y.rounded())
        placeMarks(in: panel)
        mark.bounds.size = CGSize(width: 36, height: 36)   // how it ends: full size and see-through
        mark.opacity = 0
        let grow = CABasicAnimation(keyPath: "bounds.size"), fade = CABasicAnimation(keyPath: "opacity"), both = CAAnimationGroup()
        grow.fromValue = CGSize(width: 10, height: 10)
        fade.fromValue = 1
        both.animations = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? [fade] : [grow, fade]
        both.duration = 0.4
        both.timingFunction = CAMediaTimingFunction(name: .easeOut)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak self, weak panel] in
            mark.removeFromSuperlayer()
            guard let self, let panel, self.marks === panel else { return }
            self.activeMarks.removeValue(forKey: mark)
            self.placeMarks(in: panel)
        }
        layer.addSublayer(mark)
        mark.add(both, forKey: "click")
        CATransaction.commit()
    }
}

/// The handle on the camera tile's corner: a black square with an arrow that points both ways along
/// the diagonal. Drag it and the tile grows or shrinks, its opposite corner staying where it is.
private final class Handle: NSView {
    static let side: CGFloat = 18
    var slant = true { didSet { needsDisplay = true } }
    var began: () -> Void = {}, moved: () -> Void = {}, ended: () -> Void = {}
    private var dragging = false

    init() {
        super.init(frame: .zero)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    required init?(coder _: NSCoder) { nil }

    override var isFlipped: Bool { true }   // y grows downward, so the arrow is drawn the way it looks
    override func draw(_: NSRect) {
        NSColor.black.setFill()
        bounds.fill()
        // Two corners facing away from each other. For the other slant, the same drawing mirrored left to right.
        let arrow = NSBezierPath()
        for corner in [[4, 9, 4, 4, 9, 4], [14, 9, 14, 14, 9, 14]] as [[CGFloat]] {
            let x = { (value: CGFloat) in self.slant ? value : Handle.side - value }
            arrow.move(to: CGPoint(x: x(corner[0]), y: corner[1]))
            arrow.line(to: CGPoint(x: x(corner[2]), y: corner[3]))
            arrow.line(to: CGPoint(x: x(corner[4]), y: corner[5]))
        }
        arrow.lineWidth = 1.5
        arrow.lineCapStyle = .square
        NSColor.white.setStroke()
        arrow.stroke()
    }

    override func acceptsFirstMouse(for _: NSEvent?) -> Bool { true }
    override func mouseDown(with _: NSEvent) { dragging = true; began() }
    override func mouseDragged(with _: NSEvent) { moved() }
    override func mouseUp(with _: NSEvent) { dragging = false; ended() }
    override func mouseExited(with _: NSEvent) { if !dragging { ended() } }
}

/// The window follows the camera's visible rectangle. All placement uses screen coordinates,
/// including on a display whose origin is above or to the left of the main screen.
private final class CameraTile: NSView {
    private let picture = Camera()
    private let area: CGRect
    private var shape = UserDefaults.standard.integer(forKey: Prefs.camShape)
    private var hold = CGPoint.zero
    private var dragged = false
    private var small: CGRect?         // restore this tile after an explicit click expanded it
    private var pull: (x: CGFloat, y: CGFloat)?
    private let handle = NSPanel(floating: .zero, level: .stage)
    private let grab = Handle()

    init(in area: CGRect) {
        self.area = area
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        picture.autoresizingMask = [.width, .height]
        addSubview(picture)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        handle.contentView = grab
        grab.began = { [weak self] in self?.grabbed(true) }
        grab.moved = { [weak self] in self?.stretch(to: NSEvent.mouseLocation) }
        grab.ended = { [weak self] in self?.grabbed(false) }
    }
    required init?(coder _: NSCoder) { nil }

    private var tall: CGFloat { shape == 0 ? 0.75 : 1 }
    private var inside: Bool { window?.frame.contains(NSEvent.mouseLocation) == true }
    private var onHandle: Bool { handle.isVisible && handle.frame.contains(NSEvent.mouseLocation) }

    func placeAtCorner() {
        let saved = UserDefaults.standard.double(forKey: Prefs.camWidth)
        let width = saved > 0 ? saved : min(max(area.width / 5, 96), 240)
        var tile = fitted(width: width, around: CGPoint(x: area.maxX, y: area.minY))
        tile.origin.x = max(area.minX, area.maxX - 6 - tile.width)
        tile.origin.y = min(area.minY + 6, area.maxY - tile.height)
        settle(tile)
    }

    private func fitted(width: CGFloat, around center: CGPoint) -> CGRect {
        let w = max(1, min(max(width, 64), area.width, area.height / tall)).rounded(.down)
        let h = max(1, (w * tall).rounded(.down))
        return CGRect(x: max(area.minX, min((center.x - w / 2).rounded(), area.maxX - w)),
                      y: max(area.minY, min((center.y - h / 2).rounded(), area.maxY - h)), width: w, height: h)
    }

    private func settle(_ place: CGRect, animated: Bool = false) {
        guard let window else { return }
        layer?.cornerRadius = shape == 2 && small == nil ? place.width / 2 : 0
        if small == nil { UserDefaults.standard.set(place.width, forKey: Prefs.camWidth) }
        if animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            NSAnimationContext.runAnimationGroup { motion in
                motion.duration = 0.25
                window.animator().setFrame(place, display: true)
            } completionHandler: { [weak self] in
                if let self, self.inside { self.grip() }
            }
        } else {
            window.setFrame(place, display: true)
            if pull != nil || inside { grip() }
        }
    }

    func reshape(_ shape: Int) {
        self.shape = shape
        guard small == nil, let place = window?.frame else { return }
        settle(fitted(width: place.width, around: CGPoint(x: place.midX, y: place.midY)))
    }

    func stop() {
        picture.stop()
        hideHandle()
        handle.close()
    }

    private func hideHandle() {
        if handle.isVisible { handle.orderOut(nil) }
    }

    private func grip() {
        guard let window, window.isVisible, small == nil else { return hideHandle() }
        let place = window.frame
        let side = pull ?? (place.midX < area.midX ? 1 : -1, place.midY < area.midY ? 1 : -1), size = Handle.side
        let reach = shape == 2 ? place.width / 2 * 0.7071 + size / 2 : place.width / 2
        let rise = shape == 2 ? reach : place.height / 2
        grab.slant = side.x * side.y < 0
        let corner = CGRect(x: (side.x > 0 ? place.midX + reach - size : place.midX - reach).rounded(),
                            y: (side.y > 0 ? place.midY + rise - size : place.midY - rise).rounded(),
                            width: size, height: size)
        handle.setFrame(corner.intersection(place), display: true)
        // ScreenCaptureKit may include a captured window's children. Keep the grip an independent
        // control window and stack it immediately above the camera.
        if !handle.isVisible { handle.order(.above, relativeTo: window.windowNumber) }
    }

    private func grabbed(_ held: Bool) {
        guard let place = window?.frame else { return }
        pull = held ? (place.midX < area.midX ? 1 : -1, place.midY < area.midY ? 1 : -1) : nil
        if !held, !inside, !onHandle { hideHandle() }
    }

    private func stretch(to point: CGPoint) {
        guard let pull, let place = window?.frame else { return }
        let anchor = CGPoint(x: pull.x > 0 ? place.minX : place.maxX, y: pull.y > 0 ? place.minY : place.maxY)
        let room = min(pull.x > 0 ? area.maxX - anchor.x : anchor.x - area.minX,
                       (pull.y > 0 ? area.maxY - anchor.y : anchor.y - area.minY) / tall)
        let w = max(1, min(max(abs(point.x - anchor.x), 64), room)).rounded(.down), h = max(1, (w * tall).rounded(.down))
        settle(CGRect(x: pull.x > 0 ? anchor.x : anchor.x - w, y: pull.y > 0 ? anchor.y : anchor.y - h, width: w, height: h))
    }

    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point).map { _ in self } }
    override func acceptsFirstMouse(for _: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        hold = convert(event.locationInWindow, from: nil)
        dragged = false
    }
    override func mouseDragged(with event: NSEvent) {
        guard small == nil, let window else { return }
        let to = window.convertPoint(toScreen: event.locationInWindow), place = window.frame
        window.setFrameOrigin(CGPoint(x: max(area.minX, min((to.x - hold.x).rounded(), area.maxX - place.width)),
                                      y: max(area.minY, min((to.y - hold.y).rounded(), area.maxY - place.height))))
        dragged = true
        grip()
    }
    override func mouseUp(with _: NSEvent) {
        guard !dragged, let place = window?.frame else { return }
        hideHandle()
        if let back = small {
            small = nil
            settle(fitted(width: back.width, around: CGPoint(x: back.midX, y: back.midY)), animated: true)
        } else {
            small = place
            settle(area, animated: true)
        }
    }
    override func mouseEntered(with _: NSEvent) { grip() }
    override func mouseExited(with _: NSEvent) { if pull == nil, !onHandle { hideHandle() } }
    override func scrollWheel(with event: NSEvent) {
        guard small == nil, let place = window?.frame else { return }
        settle(fitted(width: place.width + event.scrollingDeltaY, around: CGPoint(x: place.midX, y: place.midY)))
    }
    override func magnify(with event: NSEvent) {
        guard small == nil, let place = window?.frame else { return }
        settle(fitted(width: place.width * (1 + event.magnification), around: CGPoint(x: place.midX, y: place.midY)))
    }
}
