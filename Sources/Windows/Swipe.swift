import AppKit

/// Moves windows with the trackpad. Put the pointer on a window's title bar and swipe with two fingers:
/// left or right for that half of the screen, up to fill it, down to minimise, diagonally for a quarter.
/// Up fills the desktop immediately. A second upward push enters a native full-screen Space.
/// Lifting commits the other desktop placements.
/// Continuing upward past "fill" asks for the Mac's own full screen, and pinching the fingers
/// together on a title bar closes the window.
enum Swipe {
    static var say: (String) -> Void = { _ in }

    private static var tap: CFMachPort?
    private static var loop: CFRunLoop?
    private static var refused = false
    private static var observed = false
    private static let recovery = TapRecovery()
    private static let replay = DispatchQueue(label: "notch.scroll.replay", qos: .userInteractive)
    // Only the tap's thread touches the swipe state below.
    private static var active = false
    private static var momentum = SnapMomentum()
    private static var last = 0.0
    private static var travel = CGPoint.zero
    private static var sign: CGFloat = 1
    private static var pick: Place?
    private static var shown = false
    private static var anchor = CGPoint.zero
    private static var pinching = false
    private static var pinched = 0.0
    private static var squeeze: CGFloat = 0
    private static var fullScreenSwipe = FullScreenSwipe()
    private static var sentFill = false
    private static var haptic = SnapHaptic()
    private static var session = 0
    private static var window: Target?
    private static var holding: Gesture?
    private static var followUp: Target?
    private static var followUpTravel = CGPoint.zero
    private static var held: [CGEvent] = []
    private static var asked = 0
    private static var giving: Gesture?
    private static var posted = 0.0
    private static var replayMarkers = GestureReplay()
    private static let gestureKind = CGEventField(rawValue: 110)!

    private enum Gesture { case scroll, pinch }

    static var running: Bool { tap.map { CGEvent.tapIsEnabled(tap: $0) } ?? false }
    static var requested: Bool { recovery.requested }

    static func start(ask: Bool) -> String? {
        guard Permissions.trusted(ask: ask), Watchdog.allowed() else {
            if requested { stop() }
            return "NEEDS ACCESSIBILITY PERMISSION"
        }
        if tap == nil {
            guard let port = EventTap.make(CGEventMask(1 << CGEventType.scrollWheel.rawValue | 1 << EventCodes.gesture | 1 << CGEventType.leftMouseDown.rawValue),
                                           callback: { _, type, event, _ in Swipe.route(type, event).map(Unmanaged.passUnretained) }) else {
                if !refused { Log.failed(.windows, "macOS refused the scroll tap") }
                refused = true
                return "SCROLL TAP REFUSED"
            }
            tap = port
            EventTap.run(port) { loop = $0 }
        }
        guard recovery.start(explicit: ask) else { return "SCROLL TAP PAUSED · SWITCH OFF AND ON TO RETRY" }
        onTap { reset() }
        EventTap.syncActivity(active: true)
        tap.map { CGEvent.tapEnable(tap: $0, enable: true) }
        installObservers()
        Watchdog.watch()
        return nil
    }

    static func stop() {
        recovery.stop()
        tap.map { CGEvent.tapEnable(tap: $0, enable: false) }
        Windows.cancelPending()
        onTap { reset() }
        Pointer.hide()
        EventTap.syncActivity(active: Hyper.running)
    }

    private static func installObservers() {
        guard !observed else { return }
        observed = true
        let ws = NSWorkspace.shared.notificationCenter
        func abandonGestures() {
            Windows.cancelPending()
            onTap { reset() }
        }
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            ws.addObserver(forName: name, object: nil, queue: .main) { _ in abandonGestures() }
        }
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) { _ in
            abandonGestures()
        }
    }

    static func route(_ type: CGEventType, _ event: CGEvent) -> CGEvent? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            reset()
            if type == .tapDisabledByTimeout {
                switch recovery.timedOut(at: CACurrentMediaTime(), retry: { tap.map { CGEvent.tapEnable(tap: $0, enable: true) } }) {
                case .ignored: break
                case .retried:
                    DispatchQueue.global(qos: .utility).async {
                        Log.failed(.windows, "macOS switched the scroll tap off for being slow; it is back on")
                    }
                case .tripped:
                    DispatchQueue.main.async {
                        guard recovery.tripped else { return }
                        Swipe.stop()
                        Log.failed(.windows, "macOS timed out the scroll tap repeatedly; switched off to keep input responsive")
                    }
                }
            } else {
                DispatchQueue.main.async { if !running { stop() } }
            }
            return event
        }
        let marker = event.getIntegerValueField(.eventSourceUserData)
        if GestureReplay.isMarked(marker) {
            if replayMarkers.crossed(marker) { giving = nil }
            return event
        }
        if event.getIntegerValueField(.eventSourceUnixProcessID) == Int64(getpid()) { return event }
        if type == .leftMouseDown {
            Bars.mouseDown(at: event.location, modified: !event.flags.isDisjoint(with: [.maskCommand, .maskControl, .maskAlternate, .maskShift]))
            return event
        }
        if type.rawValue == EventCodes.gesture { return pinch(event) }
        guard type == .scrollWheel, event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0 else { return event }
        return scroll(event)
    }

    private static func scroll(_ event: CGEvent) -> CGEvent? {
        let phase = event.getIntegerValueField(.scrollWheelEventScrollPhase)
        let glide = event.getIntegerValueField(.scrollWheelEventMomentumPhase)
        let touch = phase == EventCodes.scrollBegan || phase == EventCodes.scrollMayBegin
        // A smooth wheel may have physical deltas but no trackpad phases.
        if momentum.consumes(glide, phase: phase,
                             unphasedMovement: event.getDoubleValueField(.scrollWheelEventPointDeltaAxis1) != 0 ||
                                               event.getDoubleValueField(.scrollWheelEventPointDeltaAxis2) != 0) { return nil }
        if holding == .scroll {
            if !touch {
                held.append(event.copy() ?? event)
                if followUp != nil { checkDirection(event) }
                return nil
            }
            give()
        }
        if giving == .scroll {
            if touch || CACurrentMediaTime() - posted > 0.25 {
                giving = nil
            } else {
                guard let copy = event.copy() else { return event }
                post(copy)
                return nil
            }
        }
        if phase == EventCodes.scrollBegan {
            if active {
                active = false
                if sentFill, pick == .fill { finish(.fill) } else { hide() }
            }
            if pinching, CACurrentMediaTime() > pinched + 1 { pinching = false; hide() }
            guard !pinching, holding == nil else { return event }
            return begin(.scroll, event)
        }
        if active, glide != EventCodes.glideNone, window == nil || (sentFill && pick == .fill) {
            // Some drivers start momentum without a separate physical end. It cannot promote Fill.
            active = false
            momentum.captured = glide != EventCodes.glideEnd
            finish(pick)
            return nil
        }
        if active, glide == EventCodes.glideNone, phase == EventCodes.scrollChanged {
            last = CACurrentMediaTime()
            if window != nil { move(event) }
            return nil
        }
        if active, phase == EventCodes.scrollEnded || phase == EventCodes.scrollCancelled {
            active = false; momentum.captured = true
            finish(phase == EventCodes.scrollEnded ? pick : nil)
            return nil
        }
        return event
    }

    /// Holds the start while the window and title bar are checked off the tap thread.
    private static func begin(_ gesture: Gesture, _ event: CGEvent) -> CGEvent? {
        guard event.flags.isDisjoint(with: [.maskCommand, .maskControl, .maskAlternate, .maskShift]) else { return event }
        holding = gesture; held = [event.copy() ?? event]
        asked += 1
        let question = asked
        Bars.ask(at: event.location, scroll: gesture == .scroll) { target in onTap { answered(question, target) } }
        DispatchQueue.global(qos: .userInteractive).asyncAfter(deadline: .now() + 0.25) { onTap { answered(question, nil) } }
        return nil
    }

    private static func answered(_ question: Int, _ target: Target?) {
        guard question == asked, let gesture = holding else { return }
        guard let target else { return give() }
        if target.followingEntry || target.followingFill {
            followUp = target
            followUpTravel = .zero
            for event in held {
                guard followUp != nil else { break }
                checkDirection(event)
            }
        } else {
            accept(gesture, target)
        }
    }

    private static func checkDirection(_ event: CGEvent) {
        guard let target = followUp else { return }
        let phase = event.getIntegerValueField(.scrollWheelEventScrollPhase)
        if phase == EventCodes.scrollEnded || phase == EventCodes.scrollCancelled { return give() }
        let physicalSign: CGFloat = NSEvent(cgEvent: event)?.isDirectionInvertedFromDevice == false ? -1 : 1
        followUpTravel = SwipeMath.advance(followUpTravel, dx: physicalSign * event.getDoubleValueField(.scrollWheelEventPointDeltaAxis2),
                                           dy: physicalSign * event.getDoubleValueField(.scrollWheelEventPointDeltaAxis1))
        switch SwipeContinuation.direction(followUpTravel, fromFill: target.followingFill) {
        case .accept: accept(.scroll, target)
        case .pass: give()
        case .undecided: break
        }
    }

    private static func accept(_ gesture: Gesture, _ target: Target) {
        guard let first = held.first else { return }
        followUp = nil
        let rest = held.dropFirst()
        holding = nil; held = []
        start(target, at: first, pinch: gesture == .pinch)
        if gesture == .scroll { move(first) }
        for event in rest { _ = gesture == .scroll ? scroll(event) : pinch(event) }
    }

    private static func give() {
        guard let gesture = holding else { return }
        followUp = nil
        holding = nil; giving = gesture
        held.forEach(post)
        held = []
    }

    private static func post(_ copy: CGEvent) {
        copy.setIntegerValueField(.eventSourceUserData, value: replayMarkers.next())
        posted = CACurrentMediaTime()
        replay.async { copy.post(tap: .cghidEventTap) }
    }

    private static func reset() {
        Bars.forgetEntry()
        followUp = nil
        holding = nil; held = []
        active = false; momentum.captured = false; pinching = false; giving = nil
        window = nil
        asked += 1
        session += 1
        hide()
    }

    private static func onTap(_ work: @escaping () -> Void) {
        guard let loop else { return work() }
        CFRunLoopPerformBlock(loop, CFRunLoopMode.commonModes.rawValue, work)
        CFRunLoopWakeUp(loop)
    }

    private static func start(_ target: Target, at event: CGEvent, pinch: Bool = false) {
        window = target; travel = .zero; pick = nil; shown = false; anchor = event.location
        fullScreenSwipe = FullScreenSwipe(startsFilled: target.desktopFilled); sentFill = false; last = CACurrentMediaTime()
        haptic = SnapHaptic()
        session += 1
        if event.type == .scrollWheel { sign = NSEvent(cgEvent: event)?.isDirectionInvertedFromDevice == false ? -1 : 1 }
        if pinch { pinching = true; squeeze = 0; pinched = last } else { active = true }
        watchStale(session)
    }

    private static func watchStale(_ current: Int) {
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1.0) {
            onTap {
                guard session == current, window != nil, active || pinching else { return }
                let idle = CACurrentMediaTime() - (pinching ? pinched : last)
                if idle >= 2.5 { reset() } else { watchStale(current) }
            }
        }
    }

    private static func finish(_ place: Place?) {
        guard let target = window else { return }
        window = nil
        let lifted = CACurrentMediaTime(), wasShown = shown, pointer = anchor
        if place == .full || (place == .fill && sentFill) { Bars.remember(target, at: pointer, since: lifted, fromFill: place == .fill) }
        let alreadyPlaced = place == .fill && sentFill
        let gestureHaptic = haptic
        shown = false
        DispatchQueue.main.async {
            guard running else { return }
            let display = Windows.displayBounds(at: pointer, fallback: target.frame)
            if let place, !alreadyPlaced { Windows.send(target, to: place, pointer: pointer, room: display.room, lifted: lifted, haptic: gestureHaptic) }
            if wasShown { Pointer.finish(place, target: target, display: display) }
        }
    }

    private static func hide() {
        shown = false
        DispatchQueue.main.async { Pointer.hide() }
    }

    private static func preview(_ place: Place?) {
        guard let target = window else { return }
        shown = true
        let point = anchor
        DispatchQueue.main.async { Pointer.show(place, target: target, at: point) }
    }

    private static func move(_ event: CGEvent) {
        let dx = sign * CGFloat(event.getDoubleValueField(.scrollWheelEventPointDeltaAxis2))
        let dy = sign * CGFloat(event.getDoubleValueField(.scrollWheelEventPointDeltaAxis1))
        travel = SwipeMath.advance(travel, dx: dx, dy: dy)
        var now = SwipeMath.place(for: travel, current: pick)
        if window?.followingEntry == true, now != .left, now != .right { now = nil }

        now = fullScreenSwipe.destination(now, current: pick, dx: dx, dy: dy, time: Double(event.timestamp) / 1_000_000_000)

        if now != pick {
            pick = now
            if now == .full {
                // A deliberate second push is the full-screen command. Retire this target now so
                // additional deltas, a stationary hold and the eventual lift cannot issue another command.
                shown = true
                finish(.full)
            } else {
                if now == .fill, !sentFill, let target = window, !target.fullScreen {
                    sentFill = true
                    let point = anchor, started = CACurrentMediaTime(), gestureHaptic = haptic
                    DispatchQueue.main.async {
                        guard running else { return }
                        Windows.send(target, to: .fill, pointer: point, room: Windows.room(at: point, fallback: target.frame), lifted: started, haptic: gestureHaptic)
                    }
                }
                preview(now)
            }
        } else if !shown, hypot(travel.x, travel.y) >= SwipeMath.previewReach {
            preview(nil)
        }
    }

    private static func pinch(_ event: CGEvent) -> CGEvent? {
        guard event.getIntegerValueField(gestureKind) == 8, let gesture = NSEvent(cgEvent: event), gesture.type == .magnify else { return event }
        let phase = gesture.phase
        if holding == .pinch {
            if phase != .began { held.append(event.copy() ?? event); return nil }
            give()
        }
        if giving == .pinch {
            if phase == .began || CACurrentMediaTime() - posted > 0.25 {
                giving = nil
            } else {
                guard let copy = event.copy() else { return event }
                post(copy)
                return nil
            }
        }
        if phase == .began, !active, holding == nil {
            if pinching { pinching = false; hide() }
            return begin(.pinch, event)
        }
        guard pinching else { return event }
        pinched = CACurrentMediaTime()
        if phase == .changed {
            squeeze += gesture.magnification
            let now = SwipeMath.pinchPlace(squeeze: squeeze, current: pick)
            if now != pick {
                pick = now
                preview(now)
            } else if !shown, squeeze <= SwipeMath.pinchPreview {
                preview(nil)
            }
        } else if phase == .ended || phase == .cancelled {
            pinching = false
            finish(phase == .ended ? pick : nil)
        }
        return nil
    }
}
