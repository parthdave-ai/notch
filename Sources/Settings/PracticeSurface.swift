import SwiftUI

/// A responder confined to the practice desktop. Unclaimed scrolls continue up to the Settings scroll view.
struct PracticeSurface: NSViewRepresentable {
    let titleBar: CGRect
    let initiallyArmed: Bool
    var desktopFilled = false
    var filledDuringSwipe: () -> Void = {}
    let started: (_ usingPointer: Bool) -> Void
    let moved: (Place?, [CGPoint]) -> Void
    let finished: (Place?) -> Void
    let cancelled: () -> Void

    func makeNSView(context: Context) -> GestureView { GestureView(self) }
    func updateNSView(_ view: GestureView, context: Context) { view.surface = self }

    static func dismantleNSView(_ view: GestureView, coordinator: ()) { view.stopListening() }

    final class GestureView: NSView {
        var surface: PracticeSurface
        private enum Input { case swipe, pinch, mouse }
        private var monitor: Any?
        private var resignObserver: NSObjectProtocol?
        private var tracking: NSTrackingArea?
        private var input: Input?
        private var armed: Bool
        private var mouseDown = false
        private var ownsMouseUp = false
        private var consumeMomentum = false
        private var completedUpwardSwipe = false
        private var travel = CGPoint.zero
        private var squeeze: CGFloat = 0
        private var target: Place?
        private var fullScreenSwipe = FullScreenSwipe()
        private var lastMouse: CGPoint?
        private var contacts: [CGPoint] = []
        override var isFlipped: Bool { true }

        init(_ surface: PracticeSurface) {
            self.surface = surface
            armed = surface.initiallyArmed
            super.init(frame: .zero)
            allowedTouchTypes = [.indirect]
            wantsRestingTouches = true
        }
        required init?(coder: NSCoder) { nil }

        // A SwiftUI ScrollView can acquire a scroll sequence before an embedded NSView is hit.
        // Inspect the event before routing so the desktop can claim a practice gesture.
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stopListening()
            guard let window else { return }
            armed = surface.initiallyArmed
            resignObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification,
                                                                     object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.cancelPractice() }
            }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp, .mouseMoved, .scrollWheel, .magnify, .gesture]) { [weak self] event in
                guard let self, let window = self.window, event.window === window, window.isVisible else { return event }
                let claimed = self.handle(event, as: event.type)
                return claimed && event.type != .mouseMoved ? nil : event
            }
        }

        func stopListening() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
            resignObserver = nil
            monitor = nil
            input = nil
            armed = false
            mouseDown = false
            ownsMouseUp = false
            lastMouse = nil
            contacts = []
            consumeMomentum = false
            completedUpwardSwipe = false
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let tracking { removeTrackingArea(tracking) }
            let area = NSTrackingArea(rect: .zero, options: [.inVisibleRect, .activeInKeyWindow, .mouseMoved, .mouseEnteredAndExited],
                                      owner: self, userInfo: nil)
            addTrackingArea(area)
            tracking = area
        }

        override func mouseMoved(with event: NSEvent) {
            _ = handle(event, as: .mouseMoved)
            super.mouseMoved(with: event)
        }

        override func mouseExited(with event: NSEvent) {
            if event.trackingArea === tracking, armed, lastMouse != nil, !mouseDown { cancelPractice() }
            super.mouseExited(with: event)
        }

        private func inside(_ point: CGPoint) -> Bool { bounds.contains(point) && visibleRect.contains(point) }

        private func cancelPractice() {
            guard armed || input != nil || completedUpwardSwipe else { return }
            completedUpwardSwipe = false
            armed = false
            input = nil
            mouseDown = false
            ownsMouseUp = false
            lastMouse = nil
            target = nil
            contacts = []
            consumeMomentum = false
            surface.cancelled()
        }

        private func begin(_ mode: Input, _ event: NSEvent) -> Bool {
            let point = convert(event.locationInWindow, from: nil)
            guard inside(point), mode == .mouse || armed || surface.titleBar.contains(point) else { return false }
            input = mode
            armed = mode == .mouse
            lastMouse = point
            travel = .zero
            squeeze = 0
            target = nil
            fullScreenSwipe = FullScreenSwipe(startsFilled: mode == .swipe && surface.desktopFilled)
            surface.started(mode == .mouse)
            report()
            return true
        }

        private func advance(dx: CGFloat, dy: CGFloat, time: Double) {
            travel = SwipeMath.advance(travel, dx: dx, dy: dy)
            let next = SwipeMath.place(for: travel, current: target)
            let previous = target
            target = fullScreenSwipe.destination(next, current: previous, dx: dx, dy: dy, time: time)
            if input == .swipe, target == .fill, previous != .fill { surface.filledDuringSwipe() }
            report()
        }

        private func movePointer(to point: CGPoint, time: Double) {
            if let lastMouse, lastMouse != point {
                advance(dx: point.x - lastMouse.x, dy: point.y - lastMouse.y, time: time)
            }
            lastMouse = point
        }

        private func report() {
            if contacts.count == 2, input != .mouse {
                surface.moved(target, contacts)
            } else {
                let x = 0.5 + travel.x / (SwipeMath.limit * 3)
                let y = 0.5 + travel.y / (SwipeMath.limit * 3)
                let gap = input == .pinch ? max(0.045, 0.17 + squeeze * 0.3) : 0.12
                surface.moved(target, [CGPoint(x: x - gap, y: y), CGPoint(x: x + gap, y: y)])
            }
        }

        private func end(cancelled: Bool) {
            let result = cancelled ? nil : target
            input = nil
            armed = false
            mouseDown = false
            lastMouse = nil
            contacts = []
            target = nil
            surface.finished(result)
        }

        func handle(_ event: NSEvent, as type: NSEvent.EventType) -> Bool {
            switch type {
            case .gesture:
                if input != nil { readContacts(event) }
                return false
            case .scrollWheel:
                if !event.momentumPhase.isEmpty {
                    completedUpwardSwipe = false
                    let claimed = consumeMomentum
                    if !event.momentumPhase.intersection([.ended, .cancelled]).isEmpty { consumeMomentum = false }
                    return claimed
                }
                // A fresh wheel or touch can arrive without an end for the previous inertial tail.
                if event.phase.contains(.mayBegin) ||
                    (event.phase.isEmpty && (event.scrollingDeltaX != 0 || event.scrollingDeltaY != 0)) {
                    consumeMomentum = false
                    completedUpwardSwipe = false
                }
                if event.phase.contains(.began) {
                    completedUpwardSwipe = false
                    consumeMomentum = false
                    if input != nil, !armed { end(cancelled: true) }
                    if event.hasPreciseScrollingDeltas { consumeMomentum = begin(.swipe, event) }
                }
                if completedUpwardSwipe {
                    if !event.phase.intersection([.ended, .cancelled]).isEmpty { completedUpwardSwipe = false }
                    return true
                }
                guard input == .swipe else { return false }
                if event.phase.contains(.cancelled) { end(cancelled: true); return true }
                if event.phase.contains(.ended) { end(cancelled: false); return true }
                let sign: CGFloat = event.isDirectionInvertedFromDevice ? 1 : -1
                let cgEvent = event.cgEvent
                let dx = cgEvent.map { CGFloat($0.getDoubleValueField(.scrollWheelEventPointDeltaAxis2)) } ?? event.scrollingDeltaX
                let dy = cgEvent.map { CGFloat($0.getDoubleValueField(.scrollWheelEventPointDeltaAxis1)) } ?? event.scrollingDeltaY
                advance(dx: dx * sign, dy: dy * sign, time: event.timestamp)
                if target == .full {
                    completedUpwardSwipe = true
                    end(cancelled: false)
                }
            case .magnify:
                if event.phase.contains(.began) {
                    if input != nil, !armed { end(cancelled: true) }
                    _ = begin(.pinch, event)
                }
                guard input == .pinch else { return false }
                if event.phase.contains(.cancelled) { end(cancelled: true); return true }
                if event.phase.contains(.ended) { end(cancelled: false); return true }
                squeeze += event.magnification
                target = SwipeMath.pinchPlace(squeeze: squeeze, current: target)
                report()
            case .leftMouseDown:
                let point = convert(event.locationInWindow, from: nil)
                guard inside(point) else { cancelPractice(); return false }
                ownsMouseUp = true
                if armed, input == .mouse { movePointer(to: point, time: event.timestamp) }
                if armed, target != nil { end(cancelled: false); return true }
                mouseDown = true
                return begin(.mouse, event)
            case .leftMouseDragged, .mouseMoved:
                guard armed else { return false }
                let point = convert(event.locationInWindow, from: nil)
                if type == .mouseMoved, !inside(point) {
                    if lastMouse != nil { cancelPractice() }
                    return false
                }
                if input == nil { return begin(.mouse, event) }
                movePointer(to: point, time: event.timestamp)
            case .leftMouseUp:
                guard ownsMouseUp else { return false }
                ownsMouseUp = false
                mouseDown = false
                let point = convert(event.locationInWindow, from: nil)
                guard inside(point) else { cancelPractice(); return true }
                if input == .mouse { movePointer(to: point, time: event.timestamp) }
                if input == .mouse, target != nil { end(cancelled: false) }
            default:
                return false
            }
            return true
        }

        private func readContacts(_ event: NSEvent) {
            let points = event.touches(matching: .touching, in: nil)
                .filter { $0.type == .indirect }
                .map { CGPoint(x: $0.normalizedPosition.x, y: 1 - $0.normalizedPosition.y) }
            contacts = points.count == 2 ? points.sorted { $0.x < $1.x } : []
            if input != nil, contacts.count == 2 { report() }
        }
        override func touchesBegan(with event: NSEvent) { readContacts(event) }
        override func touchesMoved(with event: NSEvent) { readContacts(event) }
        override func touchesEnded(with event: NSEvent) { readContacts(event) }
        override func touchesCancelled(with event: NSEvent) { contacts = [] }
    }
}
