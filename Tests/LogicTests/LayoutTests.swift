import CoreGraphics
import Testing
@testable import Logic

// Layout.swift: which windows are the title bar, toolbar or tabs of a window in the Mac's full screen,
// strict top-section eligibility rules, and polar swipe math.

@Test func nativeScrollingResumesAfterItsLastBufferedSampleCrossesTheTap() {
    var replay = GestureReplay()
    let begin = replay.next(), changed = replay.next()
    #expect(GestureReplay.isMarked(begin))
    #expect(!GestureReplay.isMarked(0))
    let early = replay.crossed(begin)
    #expect(!early)
    // A physical sample arrived before the last replayed sample, so it joined the same prefix.
    let extra = replay.next()
    let overtaken = replay.crossed(changed)
    #expect(!overtaken)
    let drained = replay.crossed(extra)
    let duplicate = replay.crossed(extra)
    #expect(drained && !duplicate)
    let nextGesture = replay.next()
    let old = replay.crossed(extra)
    let settled = replay.crossed(nextGesture)
    #expect(!old && settled)
}

@Test func lateMomentumCannotReachThePlayerAfterASnap() {
    let begin = Int64(CGMomentumScrollPhase.begin.rawValue)
    let change = Int64(CGMomentumScrollPhase.continuous.rawValue)
    var tail = SnapMomentum(captured: true)
    func consumed(_ glide: Int64, phase: Int64 = 0, movement: Bool = true) -> Bool {
        tail.consumes(glide, phase: phase, unphasedMovement: movement)
    }
    // No matter how long the run loop stalls between these samples, they are from the same snap.
    #expect(!consumed(EventCodes.glideNone, movement: false))
    #expect(consumed(begin))
    #expect(consumed(change))
    #expect(consumed(EventCodes.glideEnd, movement: false))
    #expect(!consumed(begin))

    // No momentum end arrived. A new mayBegin, began or unphased physical wheel and its tail pass.
    for phase in [EventCodes.scrollMayBegin, EventCodes.scrollBegan, 0] {
        tail.captured = true
        #expect(!consumed(EventCodes.glideNone, phase: phase, movement: phase == 0))
        #expect(!consumed(change))
    }
}

@Test func replacingDisablingAndFinishingSnapsRetiresOnlyTheRightWindowRequests() {
    let pending = WindowRequests()
    var first: WindowRequests.Request? = pending.begin(80)
    let otherWindow = pending.begin(81)
    var newer: WindowRequests.Request? = pending.begin(80)
    #expect(first?.current == false && newer?.current == true && otherWindow.current)
    first = nil
    #expect(pending.contains(80))
    newer = nil
    #expect(!pending.contains(80) && otherWindow.current)
    pending.cancelAll()
    #expect(!otherWindow.current && !pending.contains(81))
    let restarted = pending.begin(81)
    #expect(restarted.current && !otherWindow.current)
}

/// A window as wide as the screen, from `top` down, `height` tall.
func across(_ top: CGFloat, _ height: CGFloat) -> CGRect { CGRect(x: 0, y: top, width: 1512, height: height) }

@Test func stripsSeenInFullScreen() {
    #expect(across(0, 41).isTitleStrip(of: across(0, 982)))
    #expect(across(0, 41).isTitleStrip(of: across(88, 894)))
    #expect(across(41, 47).isTitleStrip(of: across(88, 894)))
    #expect(across(0, 52).isTitleStrip(of: across(52, 930)))
}

@Test func stripsLieCloseToTheirWindowsTop() {
    #expect(across(0, 41).isTitleStrip(of: across(200, 782)))
    #expect(!across(0, 41).isTitleStrip(of: across(201, 781)))
    #expect(across(50, 41).isTitleStrip(of: across(0, 982)))
    #expect(!across(51, 41).isTitleStrip(of: across(0, 982)))
}

@Test func aFilledWindowIsNeverAStrip() {
    #expect(!across(0, 982).isTitleStrip(of: across(0, 982)))
    #expect(!across(0, 900).isTitleStrip(of: across(0, 982)))
    #expect(across(0, 200).isTitleStrip(of: across(0, 982)))
    #expect(!across(0, 201).isTitleStrip(of: across(0, 982)))
}

@Test func stripsAreAsWideAsTheirWindow() {
    let page = across(0, 982)
    #expect(!CGRect(x: 0, y: 0, width: 600, height: 41).isTitleStrip(of: page))
    #expect(CGRect(x: 2, y: 0, width: 1510, height: 41).isTitleStrip(of: page))
    #expect(!CGRect(x: 3, y: 0, width: 1512, height: 41).isTitleStrip(of: page))
}

private func standardWindow(frame: CGRect = CGRect(x: 100, y: 100, width: 900, height: 650)) -> TitleBar.WindowFacts {
    TitleBar.WindowFacts(
        role: "AXWindow",
        subrole: "AXStandardWindow",
        modal: false,
        parentIsApp: true,
        hasOpenSheet: false,
        fullScreen: false,
        positionSettable: true,
        sizeSettable: true,
        hasCloseButton: true,
        hasResizeOrMinimizeButton: true,
        frame: frame
    )
}

@Test func candidateWindowRejectsTinyPopupsAndSystemProcesses() {
    #expect(TitleBar.isCandidateWindow(frame: CGRect(x: 0, y: 25, width: 800, height: 600), owner: "Safari"))
    #expect(!TitleBar.isCandidateWindow(frame: CGRect(x: 0, y: 25, width: 180, height: 600), owner: "Safari"))
    #expect(!TitleBar.isCandidateWindow(frame: CGRect(x: 0, y: 25, width: 800, height: 100), owner: "Safari"))
    for systemOwner in ["Dock", "Window Server", "Control Center", "Notification Center", "Spotlight", "SystemUIServer"] {
        #expect(!TitleBar.isCandidateWindow(frame: CGRect(x: 0, y: 0, width: 800, height: 600), owner: systemOwner))
    }
}

@Test func eligibleWindowAcceptsStandardAndFullScreenWindows() {
    #expect(TitleBar.isEligibleWindow(standardWindow()))
    var full = standardWindow()
    full.fullScreen = true
    full.positionSettable = false
    full.sizeSettable = false
    full.hasResizeOrMinimizeButton = false
    #expect(TitleBar.isEligibleWindow(full))

    var nativeFull = full
    nativeFull.subrole = "AXFullScreenWindow"
    #expect(TitleBar.isEligibleWindow(nativeFull))

    var nonFullWithFullSubrole = standardWindow()
    nonFullWithFullSubrole.subrole = "AXFullScreenWindow"
    #expect(!TitleBar.isEligibleWindow(nonFullWithFullSubrole))
}

@Test func eligibleWindowRejectsAllSubWindows() {
    for subrole in ["AXDialog", "AXSystemDialog", "AXFloatingWindow", "AXSystemFloatingWindow", "AXUnknown", nil] as [String?] {
        var w = standardWindow()
        w.subrole = subrole
        #expect(!TitleBar.isEligibleWindow(w), "subrole \(subrole ?? "nil") must be rejected")
    }
    for role in ["AXSheet", "AXPopover", "AXDrawer", "AXMenu", nil] as [String?] {
        var w = standardWindow()
        w.role = role
        #expect(!TitleBar.isEligibleWindow(w), "role \(role ?? "nil") must be rejected")
    }
    var modal = standardWindow(); modal.modal = true
    #expect(!TitleBar.isEligibleWindow(modal))
    var child = standardWindow(); child.parentIsApp = false
    #expect(!TitleBar.isEligibleWindow(child))
    var withSheet = standardWindow(); withSheet.hasOpenSheet = true
    #expect(!TitleBar.isEligibleWindow(withSheet))
    var fixed = standardWindow(); fixed.sizeSettable = false
    #expect(!TitleBar.isEligibleWindow(fixed))
    var immovable = standardWindow(); immovable.positionSettable = false
    #expect(!TitleBar.isEligibleWindow(immovable))
    var noClose = standardWindow(); noClose.hasCloseButton = false
    #expect(!TitleBar.isEligibleWindow(noClose))
    var noActions = standardWindow(); noActions.hasResizeOrMinimizeButton = false
    #expect(!TitleBar.isEligibleWindow(noActions))
    let tiny = standardWindow(frame: CGRect(x: 100, y: 100, width: 160, height: 120))
    #expect(!TitleBar.isEligibleWindow(tiny))
}

@Test func chromeHeightMatchesTrafficLightGeometryAcrossClassicElectronChromeAndUnifiedToolbars() {
    // Classic 28 pt title bar (Terminal / TextEdit): button at +7..+21 -> 28 pt (excludes body at 29+ pt).
    let classic = [CGRect(x: 108, y: 107, width: 14, height: 14)]
    #expect(TitleBar.chromeHeight(windowMinY: 100, buttonFrames: classic) == 28)

    // Electron custom title bar (VS Code / Claude / Antigravity): button at +11..+25 -> 38 pt (covers 36 pt title bar, excludes editor tabs below).
    let electron = [CGRect(x: 112, y: 111, width: 14, height: 14)]
    #expect(TitleBar.chromeHeight(windowMinY: 100, buttonFrames: electron) == 38)

    // Chrome tabbed title bar: button at +13..+27 -> 40 pt (covers tab strip, excludes URL bar at 42..80 pt).
    let chrome = [CGRect(x: 112, y: 113, width: 14, height: 14)]
    #expect(TitleBar.chromeHeight(windowMinY: 100, buttonFrames: chrome) == 40)

    // Unified Finder / Notes / Safari toolbar: button at +19..+33 -> 44 pt.
    let unified = [CGRect(x: 120, y: 119, width: 14, height: 14)]
    #expect(TitleBar.chromeHeight(windowMinY: 100, buttonFrames: unified) == 44)

    // No button frames falls back to standard 28 pt; extreme buttons are clamped to maxDepth (46 pt).
    #expect(TitleBar.chromeHeight(windowMinY: 100, buttonFrames: []) == TitleBar.standardHeight)
    let deepButton = [CGRect(x: 120, y: 126, width: 14, height: 14)]
    #expect(TitleBar.chromeHeight(windowMinY: 100, buttonFrames: deepButton) == TitleBar.maxDepth)
}

@Test func topSectionAcceptsOnlyTitleBarAndTopToolbar() {
    #expect(TitleBar.isInTopSection(depth: 14, chromeHeight: 28))
    #expect(TitleBar.isInTopSection(depth: 28, chromeHeight: 28))
    #expect(!TitleBar.isInTopSection(depth: 29, chromeHeight: 28))
    #expect(!TitleBar.isInTopSection(depth: 70, chromeHeight: 28))
    #expect(!TitleBar.isInTopSection(depth: -1, chromeHeight: 28))

    #expect(TitleBar.isInTopSection(depth: 44, chromeHeight: 38, onTopToolbar: true))
    #expect(!TitleBar.isInTopSection(depth: 48, chromeHeight: 46, onTopToolbar: true))
}

@Test func everyDesktopGestureUsesTheWindowsCurrentTopBand() {
    let screen = across(0, 982)
    let point = CGPoint(x: 400, y: 319)
    let before = CGRect(x: 200, y: 300, width: 900, height: 600)
    let after = CGRect(x: 0, y: 38, width: 756, height: 944)
    func target(at point: CGPoint, frame: CGRect) -> Target? {
        let note = WindowList.Entry(layer: 0, app: 10, owner: "Notes", number: 42, frame: frame, seen: true)
        return WindowList.target(at: point, on: screen, fullScreen: false, in: [note], ownApp: 99, cursorLevel: 100)
    }
    #expect(target(at: point, frame: before)?.number == 42)
    #expect(target(at: point, frame: after) == nil)
    #expect(target(at: CGPoint(x: 400, y: 84), frame: after)?.number == 42)
    #expect(target(at: CGPoint(x: 400, y: 85), frame: after) == nil)
}

@Test func fullScreenGesturesRequireTheTopBandOrARevealedStrip() {
    let screen = across(0, 982)
    let bezel = WindowList.Entry(layer: 20, app: 11, owner: "Window Server", number: 11, frame: across(0, 38), seen: true)
    let note = WindowList.Entry(layer: 0, app: 10, owner: "Notes", number: 42, frame: across(38, 944), seen: true)
    let strip = WindowList.Entry(layer: 10, app: 10, owner: "Notes", number: 43, frame: across(38, 64), seen: true)
    let popup = WindowList.Entry(layer: 10, app: 10, owner: "Notes", number: 44,
                                 frame: CGRect(x: 100, y: 38, width: 400, height: 64), seen: true)
    func target(y: CGFloat, windows: [WindowList.Entry]) -> Target? {
        WindowList.target(at: CGPoint(x: 400, y: y), on: screen, fullScreen: true, in: windows, ownApp: 99, cursorLevel: 100)
    }
    #expect(target(y: 18, windows: [bezel, note])?.number == 42)
    #expect(target(y: 60, windows: [strip, note])?.number == 42)
    #expect(target(y: 88, windows: [strip, note]) == nil)
    #expect(target(y: 60, windows: [popup, note]) == nil)
    #expect(target(y: 390, windows: [note]) == nil)
}

@Test func aScreenWideOverlayDoesNotBlockDesktopTitleBars() {
    let screen = across(0, 982)
    let systemOverlay = WindowList.Entry(layer: 20, app: 11, owner: "Window Server", number: 11, frame: screen, seen: true)
    let note = WindowList.Entry(layer: 0, app: 10, owner: "Notes", number: 42,
                                frame: CGRect(x: 200, y: 300, width: 900, height: 600), seen: true)
    let point = CGPoint(x: 400, y: 319)
    #expect(WindowList.target(at: point, on: screen, fullScreen: false, in: [systemOverlay, note], ownApp: 99, cursorLevel: 100)?.number == 42)
}

@Test func anApplicationsScreenWideFloatingWindowProtectsWindowsUnderneathIt() {
    let screen = across(0, 982)
    let overlay = WindowList.Entry(layer: 20, app: 11, owner: "Presentation", number: 11, frame: screen, seen: true)
    let underlying = WindowList.Entry(layer: 0, app: 10, owner: "Notes", number: 42, frame: screen, seen: true)
    for ownApp in [pid_t(99), overlay.app] { // another app's overlay or Notch's own selection
        for fullscreen in [false, true] {
            let target = WindowList.target(at: CGPoint(x: 400, y: 18), on: screen, fullScreen: fullscreen,
                                           in: [overlay, underlying], ownApp: ownApp, cursorLevel: 100)
            #expect(target == nil)
        }
    }
}

@Test func aClickThroughCanvasRequiresTheExactWindowUnderneath() {
    let screen = across(0, 982)
    let overlay = WindowList.Entry(layer: 3, app: 11, owner: "Overlay", number: 11, frame: screen, seen: true)
    let note = WindowList.Entry(layer: 0, app: 10, owner: "Notes", number: 42, frame: screen, seen: true)
    for full in [false, true] {
        func pick(_ number: CGWindowID?, own: pid_t = 99) -> CGWindowID? {
            WindowList.target(at: CGPoint(x: 400, y: 18), on: screen, fullScreen: full, in: [overlay, note],
                              ownApp: own, cursorLevel: 100, hitTest: { number })?.number
        }
        #expect(pick(note.number) == note.number)
        #expect(pick(overlay.number) == nil)
        #expect(pick(43) == nil)
        #expect(pick(nil) == nil)
        #expect(pick(note.number, own: overlay.app) == nil)
    }
}

@Test func quickFullScreenFollowUpUsesOnlyTheOriginalPointAppAndWindow() {
    let window = Target(app: 10, number: 42, frame: across(300, 600), fullScreen: false)
    let button = CGPoint(x: 52, y: 318)
    let entry = SwipeContinuation(window: window, point: button, since: 10)
    let follow = entry.target(at: button, now: 10.1, frontApp: 10)
    #expect(follow?.followingEntry == true)
    #expect(follow?.number == 42)
    #expect(follow?.fullScreen == true)
    #expect(entry.target(at: CGPoint(x: 60, y: 318), now: 10.1, frontApp: 10) == nil)
    #expect(entry.target(at: button, now: 12, frontApp: 10) == nil)
    #expect(entry.target(at: button, now: 10.1, frontApp: 11) == nil)
}

@Test func stackedWindowsMustKeepTheirIdentityFromSwipeThroughPlacement() {
    let frame = CGRect(x: 120, y: 64, width: 820, height: 640)
    var source = Target(app: 12, number: 42, frame: frame, fullScreen: false)
    #expect(source.matches(number: 42, frame: nil))
    #expect(!source.matches(number: 43, frame: frame))
    #expect(source.matches(number: nil, frame: frame))
    #expect(!source.matches(number: nil, frame: frame.offsetBy(dx: 0, dy: 640)))
    source.followingEntry = true
    #expect(!source.matches(number: nil, frame: frame))
}

@Test func onlySidewaysTravelClaimsAFullScreenFollowUp() {
    #expect(SwipeContinuation.direction(CGPoint(x: 2, y: 1)) == .undecided)
    #expect(SwipeContinuation.direction(CGPoint(x: -25, y: 2)) == .accept)
    #expect(SwipeContinuation.direction(CGPoint(x: 25, y: -2)) == .accept)
    #expect(SwipeContinuation.direction(CGPoint(x: 0, y: 25)) == .pass)
    #expect(SwipeContinuation.direction(CGPoint(x: 25, y: 25)) == .pass)
}

@Test func topToolbarMustBeAnchoredAtTopOfWindow() {
    let window = CGRect(x: 100, y: 100, width: 900, height: 650)
    let topBar = CGRect(x: 100, y: 100, width: 900, height: 44)
    let innerBar = CGRect(x: 100, y: 145, width: 900, height: 34)
    let bottomBar = CGRect(x: 100, y: 710, width: 900, height: 40)
    #expect(TitleBar.isTopToolbar(toolbarFrame: topBar, windowFrame: window, containing: CGPoint(x: 300, y: 125)))
    #expect(!TitleBar.isTopToolbar(toolbarFrame: innerBar, windowFrame: window, containing: CGPoint(x: 300, y: 150)))
    #expect(!TitleBar.isTopToolbar(toolbarFrame: bottomBar, windowFrame: window, containing: CGPoint(x: 300, y: 725)))
}

@Test func swipeMathAcceptsCrispQuickFlicksWhileRejectingTinyBrushes() {
    // Tiny finger brushes (< 20 pt) never select a snap target.
    #expect(SwipeMath.place(for: CGPoint(x: -14, y: 0), current: nil) == nil)
    #expect(SwipeMath.place(for: CGPoint(x: 0, y: 18), current: nil) == nil)

    // Crisp quick two-finger flicks (22–32 pt) select halves, fill, and minimize reliably.
    #expect(SwipeMath.place(for: CGPoint(x: -24, y: -9), current: nil) == .left)
    #expect(SwipeMath.place(for: CGPoint(x: 24, y: 8), current: nil) == .right)
    #expect(SwipeMath.place(for: CGPoint(x: 7, y: -24), current: nil) == .fill)
    #expect(SwipeMath.place(for: CGPoint(x: -6, y: 24), current: nil) == .minimize)

    // Deliberate 45° diagonals select quarters.
    #expect(SwipeMath.place(for: CGPoint(x: -18, y: -18), current: nil) == .topLeft)
    #expect(SwipeMath.place(for: CGPoint(x: 18, y: -18), current: nil) == .topRight)
    #expect(SwipeMath.place(for: CGPoint(x: -18, y: 18), current: nil) == .lowLeft)
    #expect(SwipeMath.place(for: CGPoint(x: 18, y: 18), current: nil) == .lowRight)

    // Hysteresis keeps `.left` locked when lifting fingers drifts to 31° instead of flipping into `.topLeft`.
    let drifted = CGPoint(x: -25, y: -15)   // ~31°
    #expect(SwipeMath.place(for: drifted, current: .left) == .left)

    // Radial clamping preserves exact angle at long swipe distances.
    let clamped = SwipeMath.advance(.zero, dx: -120, dy: -40)
    #expect(abs(hypot(clamped.x, clamped.y) - SwipeMath.limit) < 0.01)
    #expect(SwipeMath.place(for: clamped, current: nil) == .left)

    // Pinch requires deliberate squeeze and keeps hysteresis once armed.
    #expect(SwipeMath.pinchPlace(squeeze: -0.22, current: nil) == nil)
    #expect(SwipeMath.pinchPlace(squeeze: -0.38, current: nil) == .close)
    #expect(SwipeMath.pinchPlace(squeeze: -0.20, current: .close) == .close)
}
@Test func oneUninterruptedUpwardStrokeKeepsTheWindowOnTheDesktop() {
    var gesture = FullScreenSwipe()
    var place = gesture.destination(.fill, current: nil, dx: 0, dy: -36, time: 2)
    #expect(place == .fill)
    for step in 1...8 {
        place = gesture.destination(.fill, current: place, dx: 0, dy: -8, time: 2 + Double(step) * 0.02)
        #expect(place == .fill)
    }
    #expect(gesture.destination(.fill, current: place, dx: 0, dy: 1, time: 2.17) == .fill)
    #expect(gesture.destination(.left, current: place, dx: -30, dy: 3, time: 2.18) == .left)
    #expect(gesture.destination(.fill, current: .left, dx: 0, dy: -30, time: 2.19) == .fill)
}

@Test func shortFlickAndStationaryHoldStayOnFillUntilASecondPush() {
    var gesture = FullScreenSwipe()
    var place = gesture.destination(.fill, current: nil, dx: 0, dy: -90, time: 1)
    #expect(place == .fill)
    place = gesture.destination(.fill, current: place, dx: 0, dy: -65, time: 1.025)
    #expect(place == .fill)
    place = gesture.destination(.fill, current: place, dx: 0, dy: 0, time: 1.4)
    #expect(place == .fill)
    var second = FullScreenSwipe()
    place = second.destination(.fill, current: nil, dx: 0, dy: -30, time: 2)
    place = second.destination(.fill, current: place, dx: 0, dy: -8, time: 2.2)
    #expect(place == .fill)
    #expect(second.destination(.fill, current: place, dx: 0, dy: -11, time: 2.22) == .full)
}

@Test func slightDriftStaysOnTheDesktopUntilTheSecondPush() {
    var gesture = FullScreenSwipe()
    var placed = gesture.destination(.fill, current: nil, dx: 0, dy: -24, time: 1)
    for n in 1...12 {
        placed = gesture.destination(.fill, current: placed, dx: 0, dy: -1, time: 1 + Double(n) * 0.03)
    }
    #expect(placed == .fill)
    // A real pause may have no intervening zero-delta samples.
    #expect(gesture.destination(.fill, current: placed, dx: 0, dy: -20, time: 2.4) == .full)
}

@Test func desktopSnapOutlinesLeavePlayerInteriorsClear() {
    let room = CGRect(x: -1729, y: -307, width: 1729, height: 981)
    for place in Place.allCases {
        let outline = place.frame(in: room)
        let radius = SnapAppearance.radius(for: place, sourceIsFullScreen: false, desktopRadius: 24)
        let interior = outline.insetBy(dx: 2 * radius + SnapAppearance.keylineWidth, dy: 8)
        let strips = SnapEdge.allCases.map { $0.frame(in: outline, radius: radius) }
        for (index, strip) in strips.enumerated() {
            #expect(outline.contains(strip))
            #expect(strip.intersection(interior).isEmpty)
            #expect(strips.dropFirst(index + 1).allSatisfy { $0.intersection(strip).isEmpty })
        }
        let area = strips.reduce(CGFloat.zero) { $0 + $1.width * $1.height }
        #expect(area < outline.width * outline.height * 0.08)
    }
}

@Test func snapCornersFollowTheSourceAndDestination() {
    for radius: CGFloat in [0, 8, 16, 26] {
        for place in [Place.left, .right, .topLeft, .topRight, .lowLeft, .lowRight, .fill] {
            #expect(SnapAppearance.radius(for: place, sourceIsFullScreen: false, desktopRadius: radius) == radius)
            #expect(SnapAppearance.radius(for: place, sourceIsFullScreen: true, desktopRadius: radius) == radius)
        }
        #expect(SnapAppearance.radius(for: .full, sourceIsFullScreen: false, desktopRadius: radius) == 0)
        #expect(SnapAppearance.radius(for: .close, sourceIsFullScreen: true, desktopRadius: radius) == 0)
        #expect(SnapAppearance.radius(for: nil, sourceIsFullScreen: true, desktopRadius: radius) == 0)
        #expect(SnapAppearance.radius(for: .close, sourceIsFullScreen: false, desktopRadius: radius) == radius)
    }
}

@Test func secondShortUpwardPushAndAlreadyFilledDesktopEnterNativeFullScreen() {
    var gesture = FullScreenSwipe()
    #expect(gesture.destination(.fill, current: nil, dx: 0, dy: -23, time: 1) == .fill)
    #expect(gesture.destination(.fill, current: .fill, dx: 0, dy: -11, time: 1.165) == .fill)
    #expect(gesture.destination(.fill, current: .fill, dx: 0, dy: -13, time: 1.183) == .full)
    var sparse = FullScreenSwipe()
    #expect(sparse.destination(.fill, current: nil, dx: 0, dy: -24, time: 1) == .fill)
    #expect(sparse.destination(.fill, current: .fill, dx: 0, dy: -10, time: 1.08) == .fill)
    #expect(sparse.destination(.fill, current: .fill, dx: 0, dy: -10, time: 1.16) == .fill)
    var already = FullScreenSwipe(startsFilled: true)
    #expect(already.destination(.fill, current: nil, dx: 0, dy: -23, time: 2) == .full)
    #expect(already.destination(.minimize, current: nil, dx: 0, dy: 23, time: 2) == .minimize)
}

@Test func followUpAtTheOldTitleBarRequiresTheSameFilledWindowAndUpwardScroll() {
    let room = CGRect(x: -1400, y: 25, width: 1400, height: 870)
    var target = Target(app: 70, number: 81, frame: room, fullScreen: false)
    #expect(target.fills(room))
    target.frame.size.height -= 25
    #expect(!target.fills(room))
    let point = CGPoint(x: -750, y: 230)
    let recent = SwipeContinuation(window: target, point: point, since: 2, fromFill: true)
    #expect(recent.target(at: point, now: 2.4, frontApp: 70)?.followingFill == true)
    #expect(recent.target(at: point, now: 2.4, frontApp: 71) == nil)
    let hit = WindowList.Entry(layer: 0, app: 70, owner: "Test", number: 81, frame: room, seen: true)
    func candidate(_ list: [WindowList.Entry], continuation: Target?) -> Target? {
        WindowList.target(at: point, on: room, fullScreen: false, in: list, ownApp: 42, cursorLevel: 128, continuingFill: continuation)
    }
    #expect(candidate([hit], continuation: nil) == nil)
    #expect(candidate([hit], continuation: target)?.followingFill == true)
    let covering = WindowList.Entry(layer: 0, app: 70, owner: "Test", number: 82, frame: room, seen: true)
    #expect(candidate([covering, hit], continuation: target) == nil)
    #expect(SwipeContinuation.direction(CGPoint(x: 1, y: -23), fromFill: true) == .accept)
    #expect(SwipeContinuation.direction(CGPoint(x: 1, y: 23), fromFill: true) == .pass)
    #expect(SwipeContinuation.direction(CGPoint(x: 25, y: 0), fromFill: true) == .pass)
}

@Test func aFastFirstSwipeStaysOnTheDesktopUntilANewPush() {
    var gesture = FullScreenSwipe()
    var place = gesture.destination(.fill, current: nil, dx: 0, dy: -23, time: 4)
    place = gesture.destination(.fill, current: place, dx: 0, dy: -11, time: 4.008)
    #expect(place == .fill)
    #expect(gesture.destination(.fill, current: place, dx: 0, dy: -13, time: 4.016) == .fill)
    for i in 1...40 {
        #expect(gesture.destination(.fill, current: place, dx: 0, dy: -10, time: 4.016 + Double(i) * 0.008) == .fill)
    }
    // Fingers can settle without lifting. Tiny back-and-forth movement is common during the pause.
    for i in 1...20 {
        let nudge: CGFloat = i.isMultiple(of: 2) ? 1 : -1
        #expect(gesture.destination(.fill, current: place, dx: nudge, dy: -nudge, time: 4.336 + Double(i) * 0.01) == .fill)
    }
    #expect(gesture.destination(.fill, current: place, dx: 0, dy: -10, time: 4.55) == .fill)
    #expect(gesture.destination(.fill, current: place, dx: 0, dy: -11, time: 4.56) == .full)
}

@Test func snapDisplayFollowsWindowAreaAndUsesThePointerToBreakTies() {
    let laptop = CGRect(x: -1512, y: 0, width: 1512, height: 982)
    let monitor = CGRect(x: 0, y: 0, width: 1920, height: 1080)
    let above = CGRect(x: -500, y: -1440, width: 2560, height: 1440)
    let displays = [laptop, monitor, above]
    let pointer = CGPoint(x: -30, y: 52)
    #expect(WindowList.display(for: CGRect(x: -100, y: 42, width: 1500, height: 900), at: pointer, in: displays) == 1)
    #expect(WindowList.display(for: CGRect(x: -600, y: 42, width: 1200, height: 900), at: pointer, in: displays) == 0)
    #expect(WindowList.display(for: above, at: .zero, in: displays) == 2)
    #expect(WindowList.display(for: .zero, at: pointer, in: displays) == 0)
    #expect(WindowList.display(for: .zero, at: pointer, in: []) == nil)
}
