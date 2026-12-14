import AppKit
import os

/// Moves other apps' windows, minimises and closes them, and takes them into and out of the Mac's own full screen,
/// all through Accessibility. An app may take its time to answer, so all of it runs here, on a queue of its own:
/// neither the trackpad's tap nor Notch's main thread ever waits for an app, and every question to an app carries
/// a time limit. A newer swipe on the same window calls off an older one that is still waiting.
enum Windows {
    private static let queue = DispatchQueue(label: "notch.windows", qos: .userInteractive)
    private static let limit: Float = 0.3    // seconds an app gets to answer; a busy app is not waited for
    private static let lastGesture = OSAllocatedUnfairLock<UUID?>(initialState: nil)
    private static let glance: Float = 0.1   // the same for a look while Notch waits on a window
    private static let requests: WindowRequests = WindowRequests { id in
        queue.async { if !requests.contains(id) { changing[id] = nil } }
    }
    /// A change into or out of full screen that Notch asked of a window: when it was asked, which way, and the frame the
    /// window had before.
    private typealias Change = (since: Double, full: Bool, away: CGRect?)
    private static var changing: [CGWindowID: Change] = [:]   // windows Notch sent into or out of full screen that may still be on their way

    static func cancelPending() {
        requests.cancelAll()
        queue.async { changing.removeAll() }
    }

    /// One swipe's request, with what is needed to finish it later.
    private struct Job {
        let target: Target, place: Place, pointer: CGPoint, lifted: Double, request: WindowRequests.Request
        let haptic: SnapHaptic
        var room: CGRect
        let app: AXUIElement
        var window: AXUIElement
        var id: CGWindowID { request.id }
        /// No newer swipe on this window has come in since.
        var current: Bool { request.current }
    }

    /// The usable part of the screen at `pointer` (no menu bar, no Dock), measured from the top left of the main
    /// screen, as windows are placed. AppKit's screens are read on the main thread, so this is called there.
    static func room(at pointer: CGPoint, fallback: CGRect = .zero) -> CGRect {
        displayBounds(at: pointer, fallback: fallback).room
    }

    static func displayBounds(at pointer: CGPoint, fallback: CGRect) -> (screen: CGRect, room: CGRect) {
        let screens = NSScreen.screens
        guard let main = screens.first else { return (.zero, .zero) }
        let height = main.frame.maxY
        func quartz(_ frame: CGRect) -> CGRect {
            CGRect(x: frame.minX, y: height - frame.maxY, width: frame.width, height: frame.height)
        }
        let frames = screens.map { quartz($0.frame) }
        guard let index = WindowList.display(for: fallback, at: pointer, in: frames) else { return (.zero, .zero) }
        let screen = screens[index]
        return (quartz(screen.frame), quartz(screen.visibleFrame))
    }

    /// Sends `target` to `place`. `room` is the usable part of the screen the fingers were on, `lifted` when they came up.
    static func send(_ target: Target, to place: Place, pointer: CGPoint = .zero, room: CGRect, lifted: Double, haptic: SnapHaptic = SnapHaptic()) {
        let gesture = UUID()
        lastGesture.withLock { $0 = gesture }
        let request = requests.begin(target.number)
        queue.async {
            let app = AXUIElementCreateApplication(target.app)
            AXUIElementSetMessagingTimeout(app, limit)
            func resolve() {
                guard request.current else { return }
                if target.followingEntry || target.followingFill, NSWorkspace.shared.frontmostApplication?.processIdentifier != target.app { return }
                var list: CFTypeRef?
                let asked = AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &list)
                let windows = (asked == .success ? (list as? [AXUIElement]) : nil) ?? []
                guard request.current else { return }
                guard let (window, full) = find(target, among: windows, of: app) else {
                    guard request.current else { return }
                    if windows.isEmpty, !target.fullScreen {
                        return tell(asked == .cannotComplete ? "APP IS BUSY" : "NO WINDOW", "an app did not list its windows", code: asked)
                    }
                    // The green-button click may already have animated away while AX still reports a desktop window.
                    if target.followingEntry, CACurrentMediaTime() - lifted < 1.5 {
                        queue.asyncAfter(deadline: .now() + 0.05, execute: resolve)
                    }
                    return
                }
                let job = Job(target: target, place: place, pointer: pointer, lifted: lifted, request: request, haptic: haptic, room: room, app: app, window: window)
                if place != .minimize && place != .close {
                    bringForward(job, gesture: gesture)
                }
                // The explicit sideways follow-up can reverse entry as soon as the exact window reports full screen.
                // Other swipes finish a pending transition before applying their action.
                if !target.followingEntry, let change = changing[request.id], CACurrentMediaTime() - change.since < 3 {
                    settle(job, change) { settledJob, _ in go(settledJob, fresh: !change.full) }
                } else {
                    if target.followingEntry || target.followingFill, NSWorkspace.shared.frontmostApplication?.processIdentifier != target.app { return }
                    go(job, knownFull: full, duringEntry: target.followingEntry)
                }
            }
            resolve()
        }
    }

    /// The app's own element for the window the swipe began on, and its number: the one with the window's number,
    /// or failing that the one with its frame. Accepts both `AXStandardWindow` and `AXFullScreenWindow` (which macOS
    /// sets while an AppKit window is in native full screen).
    private static func find(_ target: Target, among windows: [AXUIElement], of app: AXUIElement) -> (AXUIElement, Bool)? {
        var match = target.window(in: app, among: windows, limit: limit)
        if match == nil, let live = WindowList.read().first(where: { $0.app == target.app && $0.number == target.number }),
           live.frame != target.frame {
            // Desktop fill can move the window before the second push. Apps without AX window IDs
            // still have to match the current, unambiguous frame of the original WindowServer window.
            var moved = target
            moved.frame = live.frame
            match = moved.window(in: app, among: windows, limit: limit)
        }
        guard let match else { return nil }
        let facts = match.values([kAXRoleAttribute, kAXSubroleAttribute, "AXFullScreen", kAXModalAttribute, "AXSheets"])
        let subrole = facts[1] as? String
        let full = (facts[2] as? Bool) == true || subrole == "AXFullScreenWindow"
        guard (facts[0] as? String) == kAXWindowRole,
              TitleBar.isStandardOrFullScreenSubrole(subrole, fullScreen: target.fullScreen || full),
              (facts[3] as? Bool) != true, (facts[4] as? [AXUIElement])?.isEmpty != false,
              !target.fullScreen || full else { return nil }
        return (match, full)
    }

    /// An app that is still activating can reclaim the foreground after the first AX raise.
    /// Only retry against that same app, while this remains the user's latest interaction.
    private static func bringForward(_ job: Job, gesture: UUID) {
        let pid = job.target.app
        let previous = NSWorkspace.shared.frontmostApplication?.processIdentifier
        func raise() {
            guard job.current, lastGesture.withLock({ $0 == gesture }) else { return }
            if NSWorkspace.shared.frontmostApplication?.processIdentifier != pid {
                _ = job.app.set(kAXFrontmostAttribute, kCFBooleanTrue)
            }
            _ = AXUIElementPerformAction(job.window, kAXRaiseAction as CFString)
            if job.window.settable(kAXMainAttribute) { _ = job.window.set(kAXMainAttribute, kCFBooleanTrue) }
        }
        raise()
        guard let previous, previous != pid else { return }
        for delay in [0.15, 0.35] {
            queue.asyncAfter(deadline: .now() + delay) {
                guard job.current, lastGesture.withLock({ $0 == gesture }),
                      NSWorkspace.shared.frontmostApplication?.processIdentifier == previous,
                      !interacted(since: job.lifted),
                      job.window.bool(kAXMinimizedAttribute) != true else { return }
                raise()
            }
        }
    }

    private static func interacted(since start: Double) -> Bool {
        let elapsed = CACurrentMediaTime() - start
        return CGEventSource.buttonState(.combinedSessionState, button: .left) ||
            [.leftMouseDown, .rightMouseDown, .keyDown].contains {
                CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) <= elapsed
            }
    }

    /// An app can replace its Accessibility element during a Space transition. Reacquire the same window,
    /// even if the user has since focused a different window of that app.
    private static func reacquire(_ job: Job) -> AXUIElement? {
        let windows = job.app.value(kAXWindowsAttribute) as? [AXUIElement] ?? []
        if let same = windows.first(where: { CFEqual($0, job.window) }) { return same }
        return job.target.window(in: job.app, among: windows, limit: limit)
    }

    /// `fresh` means the window has just come out of full screen.
    private static func go(_ job: Job, fresh: Bool = false, knownFull: Bool? = nil, duringEntry: Bool = false) {
        let full = knownFull ?? (job.window.bool("AXFullScreen") == true || job.window.string(kAXSubroleAttribute) == "AXFullScreenWindow")
        guard job.current else { return }
        switch job.place {
        case .close: close(job)   // where it is, full screen or not: its red button works there, and a document with changes asks there
        case .full: if !full { enter(job) }   // already in full screen: nothing to do
        default:
            guard full else { return act(job, fresh: fresh) }
            // Out of full screen first. macOS takes most of a second over it, and the window cannot be moved or
            // minimised before that is done.
            let away = job.window.frame
            guard job.current else { return }
            var asked = job.window.set("AXFullScreen", kCFBooleanFalse)
            if asked != .success, asked != .cannotComplete {
                // Some apps only support their green button. Let entry finish before attempting a toggle.
                if duringEntry {
                    return settle(job, (CACurrentMediaTime(), true, nil)) { ready, done in
                        guard done, NSWorkspace.shared.frontmostApplication?.processIdentifier == job.target.app else { return }
                        go(ready)
                    }
                }
                if let button = job.window.element(kAXFullScreenButtonAttribute, limit: limit) {
                    guard job.current else { return }
                    asked = AXUIElementPerformAction(button, kAXPressAction as CFString)
                }
            }
            // Refused outright (not just slow to answer): said at once, as going into full screen does.
            guard asked == .success || asked == .cannotComplete else {
                return tell(job.place == .minimize ? "WILL NOT MINIMISE" : "WILL NOT MOVE", "a window would not leave full screen", code: asked)
            }
            settle(job, (CACurrentMediaTime(), false, away)) { settledJob, done in
                guard done else { return tell(job.place == .minimize ? "WILL NOT MINIMISE" : "WILL NOT MOVE", "a window did not leave full screen in time") }
                // Once back on the Desktop Space, re-read `visibleFrame` on the main thread so the menu bar and Dock
                // are accounted for (while on the full-screen Space `visibleFrame` did not include them).
                DispatchQueue.main.async {
                    let desktopRoom = Windows.room(at: settledJob.pointer, fallback: settledJob.target.frame)
                    queue.async {
                        guard settledJob.current else { return }
                        var updated = settledJob
                        if desktopRoom.width > 0 { updated.room = desktopRoom }
                        if let live = reacquire(updated) { updated.window = live }
                        act(updated, fresh: true)
                    }
                }
            }
        }
    }

    /// Minimises or places the window. `fresh` means it has just come out of full screen.
    private static func act(_ job: Job, fresh: Bool) {
        if job.place == .minimize {
            let pause = fresh ? 0.7 - (CACurrentMediaTime() - job.lifted) : 0
            guard pause > 0 else { return minimize(job) }
            return queue.asyncAfter(deadline: .now() + pause) { if job.current { minimize(job) } }   // unless a newer swipe came
        }
        guard let placed = place(job, onLanding: { confirm(job) }) else { return }
        // Some apps clamp the first resize to their previous display until the next layout pass.
        // A Space exit can also restore the old frame even after a successful first readback.
        let requested = job.place.frame(in: job.room)
        let short = placed.width + 2 < requested.width || placed.height + 2 < requested.height
        guard fresh || short || job.place == .fill else { return }
        for delay in (fresh ? [0.3, 0.65] : [0.19, 0.45]) {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                let latestRoom = Windows.room(at: job.pointer, fallback: job.target.frame)
                queue.async {
                    guard job.current, !latestRoom.isEmpty, !interacted(since: job.lifted) else { return }
                    var currentJob = job
                    currentJob.room = latestRoom
                    if fresh, let live = reacquire(currentJob) { currentJob.window = live }
                    let want = currentJob.place.frame(in: latestRoom)
                    guard let now = currentJob.window.frame, !near(now, want, within: 1) else { return }
                    if !fresh {
                        guard near(latestRoom, job.room, within: 2),
                              NSWorkspace.shared.frontmostApplication?.processIdentifier == job.target.app,
                              near(now, placed, within: 2) || near(now.origin, want.origin, within: 2),
                              now.width + 2 < want.width || now.height + 2 < want.height,
                              currentJob.window.bool("AXFullScreen") != true,
                              currentJob.window.bool(kAXMinimizedAttribute) != true else { return }
                    }
                    place(currentJob)
                }
            }
        }
    }

    /// Feedback follows the first confirmed result. Placement retries and changing the preview stay silent.
    private static func confirm(_ job: Job) {
        DispatchQueue.main.async {
            guard Swipe.running, job.current else { return }
            job.haptic.confirm()
            SnapSound.play(job.place)
        }
    }

    /// Waits for `change` (into or out of full screen) to be done, re-acquiring the window element if the app
    /// replaced its `AXWindow` when switching between `AXFullScreenWindow` and `AXStandardWindow`, and waiting for the
    /// Space itself to leave full screen before reading Desktop bounds.
    private static func settle(_ job: Job, _ change: Change, then: @escaping (Job, Bool) -> Void) {
        changing[job.id] = change
        var currentJob = job
        var display = CGDirectDisplayID(0), found = UInt32(0)
        CGGetDisplaysWithPoint(job.pointer, 1, &display, &found)
        if found == 0 { display = CGMainDisplayID() }
        var last: CGRect?, there = false
        var exitAttempts = 0, lastExit = change.since
        wait(job, most: 2.5, until: {
            AXUIElementSetMessagingTimeout(currentJob.window, glance)
            defer { AXUIElementSetMessagingTimeout(currentJob.window, limit) }
            var fullState = currentJob.window.bool("AXFullScreen")
            if fullState == nil, let live = reacquire(currentJob) {
                currentJob.window = live
                AXUIElementSetMessagingTimeout(currentJob.window, glance)
                fullState = currentJob.window.bool("AXFullScreen")
            }
            if fullState == nil, let subrole = currentJob.window.string(kAXSubroleAttribute) {
                fullState = subrole == "AXFullScreenWindow"
            }
            // macOS can acknowledge an exit during its entry animation without acting on it. Setting false again
            // is safe even if the first exit starts between the read and the write.
            let time = CACurrentMediaTime()
            if job.target.followingEntry, !change.full, fullState == true, exitAttempts < 6, time - lastExit >= 0.25,
               NSWorkspace.shared.frontmostApplication?.processIdentifier == job.target.app, job.current {
                _ = currentJob.window.set("AXFullScreen", kCFBooleanFalse)
                exitAttempts += 1
                lastExit = time
            }
            let spaceFull = Spaces.fullScreen(on: display)
            let spaceSettled = spaceFull == change.full || time - change.since > 1.2
            there = (fullState == change.full) && spaceSettled
            guard there, let now = currentJob.window.frame else { last = nil; return false }
            if !change.full, job.place.canPlaceOnDesktop(windowFull: fullState, spaceFull: spaceFull, frame: now) { return true }
            guard now != change.away || time - change.since > 1 else { last = nil; return false }
            defer { last = now }
            return now == last
        }) { done in
            changing[job.id] = nil
            then(currentJob, done || there)
        }
    }

    /// Looks every 50 ms, for at most `most` seconds, until `ready` says so. Stops without a word if a newer swipe on
    /// the same window came in meanwhile.
    private static func wait(_ job: Job, most: Double, until ready: @escaping () -> Bool, then: @escaping (Bool) -> Void) {
        let start = CACurrentMediaTime()
        func look() {
            guard job.current else { return }
            let finished = ready()
            guard job.current else { return }
            if finished { return then(true) }
            if CACurrentMediaTime() - start >= most { return then(false) }
            queue.asyncAfter(deadline: .now() + 0.05, execute: look)
        }
        look()
    }

    /// Into the Mac's own full screen. Said under the notch only if the window refuses, or never gets there.
    private static func enter(_ job: Job) {
        let away = job.window.frame
        func setFullScreen(_ live: Job) {
            guard live.current else { return }
            let asked = live.window.set("AXFullScreen", kCFBooleanTrue)
            guard asked == .success || asked == .cannotComplete else {
                return tell("NO FULL SCREEN", "a window would not go full screen", code: asked)
            }
            settle(live, (CACurrentMediaTime(), true, away)) { settled, done in
                if done { confirm(settled) }
                else { tell("NO FULL SCREEN", "a window did not reach full screen in time") }
            }
        }
        // AppKit and browser windows may expose the green control under either attribute.
        // A zoom-only button cannot create a native Space.
        var button = job.window.element(kAXFullScreenButtonAttribute, limit: limit)
        if button == nil, let zoom = job.window.element(kAXZoomButtonAttribute, limit: limit),
           zoom.string(kAXSubroleAttribute) == kAXFullScreenButtonSubrole { button = zoom }
        guard let button else { return setFullScreen(job) }
        guard job.current else { return }
        let pressed = AXUIElementPerformAction(button, kAXPressAction as CFString)
        guard pressed == .success || pressed == .cannotComplete else { return setFullScreen(job) }
        settle(job, (CACurrentMediaTime(), true, away)) { live, done in
            if done { confirm(job) }
            else { setFullScreen(live) }   // Setting true is safe even if a slow button press just landed.
        }
    }

    /// Down into the Dock. Done when the window says it is minimised; said under the notch only if it never is.
    private static func minimize(_ job: Job) {
        guard job.current else { return }
        let asked = job.window.set(kAXMinimizedAttribute, kCFBooleanTrue)
        guard asked == .success || asked == .cannotComplete else { return tell("WILL NOT MINIMISE", "a window would not minimise", code: asked) }
        var last = CACurrentMediaTime(), asks = 1
        wait(job, most: 2.5, until: {
            AXUIElementSetMessagingTimeout(job.window, glance)
            guard let minimized = job.window.bool(kAXMinimizedAttribute) else { return false }   // no answer: busy, perhaps minimising
            if minimized { return true }
            // It says it is not minimised. A minimise takes about 0.6 s; one that macOS undid (a window that was still on
            // its way out of full screen: see `act`) is asked again, twice at most.
            if asks < 3, CACurrentMediaTime() - last > 0.8, job.current {
                asks += 1
                last = CACurrentMediaTime()
                _ = job.window.set(kAXMinimizedAttribute, kCFBooleanTrue)
            }
            return false
        }) { done in
            if done { confirm(job) }
            else { tell("WILL NOT MINIMISE", "a window did not minimise in time") }
        }
    }

    /// Presses the window's own red button, so a document with unsaved changes still asks first, and a window in full
    /// screen closes where it is. What the app answers to the press is no guide: one that stops to ask may not answer
    /// in time although all is well. So the window list is looked at afterwards, which asks the app nothing: the
    /// window gone (or its app gone) is closed; a new window of the app (a sheet, an alert) is the app asking first.
    /// Only a window still there with nothing new after 1.5 seconds says so under the notch.
    private static func close(_ job: Job) {
        guard let button = job.window.element(kAXCloseButtonAttribute, limit: limit) else { return tell("WILL NOT CLOSE", "a window's close button was not found") }
        let before = Set(WindowList.numbers(onScreenFor: job.target.app))
        guard job.current else { return }
        let pressed = AXUIElementPerformAction(button, kAXPressAction as CFString)
        var closed = false
        wait(job, most: 1.5, until: {
            if kill(job.target.app, 0) != 0, errno == ESRCH { closed = true; return true }
            let now = Set(WindowList.numbers(onScreenFor: job.target.app))
            closed = !now.contains(job.id)
            return closed || !now.subtracting(before).isEmpty   // a new sheet may ask about saving
        }) { done in
            if closed { confirm(job) }
            // An app that did not answer the press in time and shows nothing may be busy: that is not a refusal.
            if !done, pressed != .cannotComplete { tell("WILL NOT CLOSE", "a window did not close", code: pressed) }
        }
    }

    /// Puts the window in its place exactly: each edge on a whole point and shared with the place next to it, the
    /// fewest changes sent (none when it is there already), read back and put right. Returns where it ended.
    @discardableResult
    private static func place(_ job: Job, onLanding: (() -> Void)? = nil) -> CGRect? {
        let window = job.window, room = job.room, unit = job.place.unit
        func x(_ part: CGFloat) -> CGFloat { (room.minX + part * room.width).rounded() }
        func y(_ part: CGFloat) -> CGFloat { (room.minY + part * room.height).rounded() }
        let want = job.place.frame(in: room)
        guard room.width > 0, let was = window.frame else { tell("WILL NOT MOVE", "a window did not say where it is, or there was no screen"); return nil }
        guard job.current else { return nil }
        // Within a point is there: Chrome and Claude keep an odd height a point short (1070 for 1071), and asking them
        // again only makes them lay out their page for nothing.
        if near(was, want, within: 1) {
            onLanding?()
            return was
        }
        func size(_ size: CGSize) {
            guard job.current else { return }
            var size = size
            if let value = AXValueCreate(.cgSize, &size) { _ = window.set(kAXSizeAttribute, value) }
        }
        @discardableResult func move(_ origin: CGPoint) -> AXError {   // the app's answer, for the log
            guard job.current else { return .cannotComplete }
            var origin = origin
            guard let value = AXValueCreate(.cgPoint, &origin) else { return .failure }
            return window.set(kAXPositionAttribute, value)
        }
        // Pick the order that fits the display best. Only repeat the resize before readback if the old
        // origin could have caused macOS to clamp the requested size.
        let resize = !near(was.size, want.size, within: 1), reposition = !near(was.origin, want.origin)   // a size a point short is the app's own
        let resizeOverflow = overflow(CGRect(origin: was.origin, size: want.size), room)
        if resizeOverflow <= overflow(CGRect(origin: want.origin, size: was.size), room) {
            if resize { size(want.size) }
            if reposition { move(want.origin) }
            if resize && reposition && resizeOverflow > 0 { size(want.size) }
        } else {
            if reposition { move(want.origin) }
            if resize { size(want.size) }
        }
        var got = window.frame
        if got == nil {
            usleep(40_000)   // give a reflowing Electron/web window a moment to answer before reading back
            got = window.frame
        }
        guard var currentFrame = got else { return want }
        if !near(currentFrame.size, want.size, within: 1) {
            size(want.size)
            currentFrame = window.frame ?? currentFrame
        }
        var at = want.origin
        // A point short is not a size of the app's own: macOS keeps a window a point above the Dock when it is sized
        // down to it, and Chrome and Claude keep odd heights a point short. The window then stays on its place's
        // lines, so it meets its neighbours exactly (moved down a point instead, a lower quarter left a gap above it).
        if !near(currentFrame.size, want.size, within: 1) {
            // The app keeps a size of its own (a smallest size, or whole lines of text). Its outer edges still go flush
            // with the screen's, so any difference is in the middle; but never past the screen's edges, and when it is
            // too big to fit, its top and left edges stay on the screen.
            at.x = unit.maxX == 1 && unit.minX > 0 ? x(1) - currentFrame.width : x(unit.minX)
            at.y = unit.maxY == 1 && unit.minY > 0 ? y(1) - currentFrame.height : y(unit.minY)
            at = CGPoint(x: max(x(0), min(at.x, x(1) - currentFrame.width)), y: max(y(0), min(at.y, y(1) - currentFrame.height)))
        }
        var answer = AXError.success   // the app's answer to the last move
        if !near(currentFrame.origin, at) {   // also puts right an origin that the app or macOS moved on the way
            answer = move(at)
            if let last = window.frame { currentFrame = last }
        }
        guard job.current else { return nil }
        if !near(currentFrame.origin, at, within: 1) { tell("WILL NOT MOVE", "a window would not move", code: answer) }
        else if near(currentFrame, want, within: 1) || !near(currentFrame, was, within: 1) { onLanding?() }
        return currentFrame
    }

    /// How far `frame` sticks out of `room`, all four sides added up.
    private static func overflow(_ frame: CGRect, _ room: CGRect) -> CGFloat {
        max(0, room.minX - frame.minX) + max(0, frame.maxX - room.maxX) + max(0, room.minY - frame.minY) + max(0, frame.maxY - room.maxY)
    }

    private static func near(_ a: CGRect, _ b: CGRect, within: CGFloat = 0.5) -> Bool {
        abs(a.minX - b.minX) <= within && abs(a.minY - b.minY) <= within && abs(a.width - b.width) <= within && abs(a.height - b.height) <= within
    }
    private static func near(_ a: CGPoint, _ b: CGPoint, within: CGFloat = 0.5) -> Bool { abs(a.x - b.x) <= within && abs(a.y - b.y) <= within }
    private static func near(_ a: CGSize, _ b: CGSize, within: CGFloat = 0.5) -> Bool { abs(a.width - b.width) <= within && abs(a.height - b.height) <= within }

    /// A short line under the notch, said on the main thread, and what failed in the Mac's log: `what`, in the code's own
    /// words, with the app's answer if there was one. Never a window's title or an app's name.
    private static func tell(_ line: String, _ what: StaticString, code: AXError? = nil) {
        Log.failed(.windows, what, code: code.map { Int($0.rawValue) })
        DispatchQueue.main.async { Swipe.say(line) }
    }
}
