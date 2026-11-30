import AppKit

/// Moves windows with the trackpad. Put the pointer on a window's title bar and swipe with two fingers:
/// left or right for that half of the screen, up to fill it, down to minimise, diagonally for a quarter.
/// While the fingers are down the pointer becomes a small picture of the screen with the chosen part
/// lit; change direction and the picture follows. Lifting the fingers moves the window.
/// Resting on "fill" and then going further up asks for the Mac's own full screen, and pinching the fingers
/// together on a title bar closes the window.
enum Swipe {
    static var say: (String) -> Void = { _ in }

    private static var tap: CFMachPort?
    private static var loop: CFRunLoop?
    private static var refused = false
    private static var observed = false
    private static var timeouts: [Double] = []
    private static let replay = DispatchQueue(label: "notch.scroll.replay", qos: .userInteractive)
    // Only the tap's thread touches the swipe state below.
    private static var active = false
    private static var coasting = false
    private static var last = 0.0
    private static var travel = CGPoint.zero
    private static var sign: CGFloat = 1
    private static var pick: Place?
    private static var shown = false
    private static var anchor = CGPoint.zero
    private static var pinching = false
    private static var pinched = 0.0
    private static var squeeze: CGFloat = 0
    private static var slow = 0.0
    private static var crept = CGPoint.zero
    private static var filled = false
    private static var paused = false
    private static var further: CGFloat = 0
    private static var session = 0
    private static var window: Target?
    private static var holding: Gesture?
    private static var followUp: Target?
    private static var followUpTravel = CGPoint.zero
    private static var held: [CGEvent] = []
    private static var asked = 0
    private static var giving: Gesture?
    private static var posted = 0.0
    private static let mark: Int64 = 0x4E6F_7463   // "Notc"
    private static let gestureKind = CGEventField(rawValue: 110)!
    private static let reach = SwipeMath.reach

    private enum Gesture { case scroll, pinch }

    static var running: Bool { tap.map { CGEvent.tapIsEnabled(tap: $0) } ?? false }

    static func start(ask: Bool) -> String? {
        guard Permissions.trusted(ask: ask), Watchdog.allowed() else { return "NEEDS ACCESSIBILITY PERMISSION" }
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
        onTap { reset() }
        EventTap.syncActivity(active: true)
        tap.map { CGEvent.tapEnable(tap: $0, enable: true) }
        installObservers()
        Watchdog.watch()
        return nil
    }

    static func stop() {
        tap.map { CGEvent.tapEnable(tap: $0, enable: false) }
        onTap { reset() }
        Pointer.show(nil, at: .zero)
        EventTap.syncActivity(active: Hyper.running)
    }

    private static func installObservers() {
        guard !observed else { return }
        observed = true
        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { _ in
            onTap { reset() }
        }
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) { _ in
            onTap { reset() }
        }
    }

    static func route(_ type: CGEventType, _ event: CGEvent) -> CGEvent? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            reset()
            if type == .tapDisabledByTimeout {
                let now = CACurrentMediaTime()
                timeouts.removeAll { now - $0 > HyperState.timeoutWindow }
                timeouts.append(now)
                if timeouts.count <= HyperState.maxTimeouts {
                    tap.map { CGEvent.tapEnable(tap: $0, enable: true) }
                    DispatchQueue.global(qos: .utility).async {
                        Log.failed(.windows, "macOS switched the scroll tap off for being slow; it is back on")
                    }
                } else {
                    DispatchQueue.main.async {
                        Swipe.stop()
                        Log.failed(.windows, "macOS timed out the scroll tap repeatedly; switched off to keep input responsive")
                    }
                }
            }
            return event
        }
        if event.getIntegerValueField(.eventSourceUserData) == mark || event.getIntegerValueField(.eventSourceUnixProcessID) == Int64(getpid()) { return event }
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
                post(event)
                if glide == EventCodes.glideEnd || phase == EventCodes.scrollCancelled { giving = nil }
                return nil
            }
        }
        if phase == EventCodes.scrollBegan {
            if active { active = false; hide() }
            coasting = false
            if pinching, CACurrentMediaTime() > pinched + 1 { pinching = false; hide() }
            guard !pinching, holding == nil else { return event }
            return begin(.scroll, event)
        }
        if active, phase == EventCodes.scrollChanged {
            last = CACurrentMediaTime()
            move(event)
            return nil
        }
        if active, phase == EventCodes.scrollEnded || phase == EventCodes.scrollCancelled {
            active = false; coasting = true; last = CACurrentMediaTime()
            finish(phase == EventCodes.scrollEnded ? pick : nil, at: event.location)
            return nil
        }
        if coasting, glide != EventCodes.glideNone {
            let now = CACurrentMediaTime()
            guard now <= last + 0.25 else { coasting = false; return event }
            last = now
            if glide == EventCodes.glideEnd { coasting = false }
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
        if target.followingEntry {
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
        followUpTravel = SwipeMath.advance(followUpTravel, dx: event.getDoubleValueField(.scrollWheelEventPointDeltaAxis2),
                                           dy: event.getDoubleValueField(.scrollWheelEventPointDeltaAxis1))
        switch FullScreenEntry.direction(followUpTravel) {
        case .horizontal: accept(.scroll, target)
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

    private static func post(_ event: CGEvent) {
        guard let copy = event.copy() else { return }
        copy.setIntegerValueField(.eventSourceUserData, value: mark)
        posted = CACurrentMediaTime()
        replay.async { copy.post(tap: .cghidEventTap) }
    }

    private static func reset() {
        Bars.forgetEntry()
        followUp = nil
        holding = nil; held = []
        active = false; coasting = false; pinching = false; giving = nil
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
        window = target; travel = .zero; pick = nil; shown = false; anchor = event.location; filled = target.filled
        paused = false; further = 0; slow = CACurrentMediaTime(); crept = .zero; last = slow
        session += 1
        if event.type == .scrollWheel { sign = NSEvent(cgEvent: event)?.isDirectionInvertedFromDevice == false ? -1 : 1 }
        if pinch { pinching = true; squeeze = 0; pinched = slow } else { active = true; coasting = false }
        watchStale(session)
    }

    private static func watchStale(_ current: Int) {
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1.0) {
            onTap {
                guard session == current, active || pinching else { return }
                let idle = CACurrentMediaTime() - (pinching ? pinched : last)
                if idle >= 2.5 { reset() } else { watchStale(current) }
            }
        }
    }

    private static func finish(_ place: Place?, at pointer: CGPoint) {
        guard let target = window else { return }
        window = nil
        let lifted = CACurrentMediaTime(), wasShown = shown
        if place == .full { Bars.remember(target, at: anchor, since: lifted) }
        shown = false
        DispatchQueue.main.async {
            if wasShown { Pointer.show(nil, at: .zero) }
            if let place { Windows.send(target, to: place, pointer: pointer, room: Windows.room(at: pointer, fallback: target.frame), lifted: lifted) }
        }
    }

    private static func hide() {
        shown = false
        DispatchQueue.main.async { Pointer.show(nil, at: .zero) }
    }

    private static func move(_ event: CGEvent) {
        let dx = sign * CGFloat(event.getDoubleValueField(.scrollWheelEventPointDeltaAxis2))
        let dy = sign * CGFloat(event.getDoubleValueField(.scrollWheelEventPointDeltaAxis1))
        travel = SwipeMath.advance(travel, dx: dx, dy: dy)
        var now = SwipeMath.place(for: travel, current: pick)
        if window?.followingEntry == true, now != .left, now != .right { now = nil }

        let up = -dy
        let across2 = CGFloat(event.getDoubleValueField(.scrollWheelEventPointDeltaAxis2))
        let time = CACurrentMediaTime()
        if now == .fill, pick == .fill || pick == .full {
            if !paused, time >= slow + 0.1 { paused = true; further = 0 }
            crept.x += across2; crept.y += up
            if abs(crept.x) + abs(crept.y) >= 5 { slow = time; crept = .zero }
            if paused { further = min(max(further + up, 0), reach * 2) }
            if paused, further >= reach * 0.9 || (pick == .full && further >= reach * 0.5) { now = .full }
        } else {
            paused = false; further = 0; slow = time; crept = .zero
        }
        if now == .fill, filled { now = .full }

        if now != pick {
            pick = now
            Knock.knock(twice: now?.whole == true)
            let at = shown ? nil : anchor
            shown = true
            DispatchQueue.main.async { Pointer.show(.some(now), at: at) }
        } else if !shown, hypot(travel.x, travel.y) >= SwipeMath.previewReach {
            shown = true
            let startPoint = anchor
            DispatchQueue.main.async { Pointer.show(.some(nil), at: startPoint) }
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
                post(event)
                if phase == .ended || phase == .cancelled { giving = nil }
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
                Knock.knock(twice: now?.whole == true)
                let at = shown ? nil : anchor
                shown = true
                DispatchQueue.main.async { Pointer.show(.some(now), at: at) }
            } else if !shown, squeeze <= SwipeMath.pinchPreview {
                shown = true
                let startPoint = anchor
                DispatchQueue.main.async { Pointer.show(.some(nil), at: startPoint) }
            }
        } else if phase == .ended || phase == .cancelled {
            pinching = false
            finish(phase == .ended ? pick : nil, at: event.location)
        }
        return nil
    }
}
