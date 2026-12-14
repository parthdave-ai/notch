// Run on a Mac with the candidate installed, Window Snapping enabled, and Accessibility
// available to the terminal: swift Tests/InstalledWindowGestures.swift
// Posts trackpad-shaped events to a temporary window and observes the actual window after Notch acts.
import AppKit

struct GestureFailure: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

@MainActor func verifyGestures() async throws {
    guard AXIsProcessTrusted() else { throw GestureFailure("The terminal needs Accessibility to post test events.") }
    let previous = NSWorkspace.shared.frontmostApplication
    NSApp.setActivationPolicy(.regular)
    let window = NSWindow(contentRect: CGRect(x: 100, y: 100, width: 620, height: 360),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
    window.title = "Notch gesture verification"
    window.isReleasedWhenClosed = false
    window.collectionBehavior = [.fullScreenPrimary]
    window.center()
    window.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
    defer {
        window.close()
        if NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid() { previous?.activate() }
    }
    guard let primary = NSScreen.screens.first, let screen = window.screen else { throw GestureFailure("No display") }
    let original = window.frame
    func titlePoint() -> CGPoint { CGPoint(x: window.frame.midX, y: primary.frame.maxY - window.frame.maxY + 10) }
    func filled() -> Bool {
        let f = window.frame, r = screen.visibleFrame
        return !window.styleMask.contains(.fullScreen) && abs(f.minX-r.minX) <= 2 && abs(f.maxX-r.maxX) <= 2
            && abs(f.minY-r.minY) <= 2 && abs(f.maxY-r.maxY) <= 2
    }
    func assertOwns(_ point: CGPoint, frontPID: pid_t = getpid()) throws {
        let entries = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[CFString: Any]] ?? []
        let hit = entries.first { item in
            item[kCGWindowLayer] as? Int == 0 &&
                (item[kCGWindowBounds] as? NSDictionary).flatMap(CGRect.init(dictionaryRepresentation:))?.contains(point) == true
        }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == frontPID,
              hit?[kCGWindowNumber] as? Int == window.windowNumber else { throw GestureFailure("The temporary window lost focus or is obscured.") }
    }
    func waitFor(_ name: String, _ observed: @MainActor () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !observed() {
            guard ContinuousClock.now < deadline else { throw GestureFailure(name) }
            try await Task.sleep(for: .milliseconds(15))
        }
        print("PASS " + name)
    }
    func scroll(_ phase: CGScrollPhase, dy: Int = 0, at point: CGPoint) {
        let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: 0, wheel3: 0)!
        event.location = point
        event.flags = []
        event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        event.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(phase.rawValue))
        let direction = NSEvent(cgEvent: event)?.isDirectionInvertedFromDevice == false ? -1 : 1
        event.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: Int64(direction * dy))
        event.post(tap: .cghidEventTap)
    }
    func startUp(at point: CGPoint) throws {
        try assertOwns(point)
        scroll(.began, at: point)
        scroll(.changed, dy: -23, at: point)
    }
    func reset() async throws {
        if window.styleMask.contains(.fullScreen) {
            try await Task.sleep(for: .milliseconds(700))
            window.toggleFullScreen(nil)
            try await waitFor("Return to the desktop") { !window.styleMask.contains(.fullScreen) }
            try await Task.sleep(for: .milliseconds(700))
        }
        window.setFrame(original, display: true)
        try await Task.sleep(for: .milliseconds(300))
    }
    try await Task.sleep(for: .milliseconds(500))
    if CommandLine.arguments.contains("--displays") {
        let screens = NSScreen.screens.sorted { $0.visibleFrame.width < $1.visibleFrame.width }
        guard screens.count > 1 else { throw GestureFailure("Connect a second display for this test.") }
        // Reproduce an always-on-top, click-through canvas such as a screen annotation tool.
        let canvas = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        canvas.level = .floating
        canvas.ignoresMouseEvents = true
        canvas.isOpaque = false
        canvas.backgroundColor = .clear
        canvas.hasShadow = false
        canvas.isReleasedWhenClosed = false
        defer { canvas.close() }
        for display in screens + [screens[0]] {
            let room = display.visibleFrame
            canvas.setFrame(display.frame, display: true)
            canvas.orderFrontRegardless()
            window.setFrame(CGRect(x: room.midX - 340, y: room.midY - 210, width: 680, height: 420), display: true)
            try await Task.sleep(for: .milliseconds(120))
            let point = titlePoint()
            try startUp(at: point)
            scroll(.ended, at: point)
            try await Task.sleep(for: .milliseconds(650))
            print("Display", display.localizedName, "expected", room, "actual", window.frame)
            guard !window.styleMask.contains(.fullScreen), window.screen == display,
                  abs(window.frame.minX - room.minX) <= 2, abs(window.frame.minY - room.minY) <= 2,
                  abs(window.frame.maxX - room.maxX) <= 2, abs(window.frame.maxY - room.maxY) <= 2
            else { throw GestureFailure("The moved window must fill the destination display’s work area.") }
        }
        print("PASS Desktop fill follows the window across displays and back")
        canvas.orderOut(nil)
        let small = screens[0].visibleFrame, large = screens[screens.count - 1].visibleFrame
        if small.width + 100 < large.width {
            // Simulate an app retaining the old display’s limits during its first layout on the new screen.
            window.maxSize = small.size
            window.setFrame(CGRect(x: large.minX + 60, y: large.midY - 220, width: small.width, height: 440), display: true)
            try await Task.sleep(for: .milliseconds(100))
            let point = titlePoint()
            try startUp(at: point)
            scroll(.ended, at: point)
            try await Task.sleep(for: .milliseconds(130))
            window.maxSize = NSSize(width: 10000, height: 10000)
            try await Task.sleep(for: .milliseconds(620))
            print("After delayed layout", window.frame)
            guard abs(window.frame.width - large.width) <= 2, abs(window.frame.height - large.height) <= 2,
                  abs(window.frame.minX - large.minX) <= 2, abs(window.frame.maxY - large.maxY) <= 2 else {
                throw GestureFailure("The destination must be filled once the old display’s size limit clears.")
            }
            print("PASS Recovered from a temporary limit at the source display’s size")
        }
        return
    }
    var point = titlePoint()
    try startUp(at: point)
    try await waitFor("First upward push fills the desktop before lifting") { filled() }
    scroll(.ended, at: point)
    try await Task.sleep(for: .milliseconds(200))
    try startUp(at: point)
    try await waitFor("Second upward swipe at the original point enters a native Space") { window.styleMask.contains(.fullScreen) }
    scroll(.ended, at: point)
    try await reset()

    let room = screen.visibleFrame
    let half = floor(room.width / 2)
    let rightTile = CGRect(x: room.minX + half, y: room.minY, width: room.width - half, height: room.height)
    window.setFrame(rightTile, display: true)
    try await Task.sleep(for: .milliseconds(200))
    point = titlePoint()
    try startUp(at: point)
    try await Task.sleep(for: .milliseconds(12))
    scroll(.changed, dy: -20, at: point)
    try await Task.sleep(for: .milliseconds(12))
    scroll(.changed, dy: -16, at: point)
    try await Task.sleep(for: .milliseconds(250))
    guard filled() else { throw GestureFailure("The right tile must stay desktop-filled while fingers rest between pushes.") }
    print("PASS The first stroke from a half-width window keeps the desktop visible while fingers rest")
    scroll(.changed, dy: -11, at: point)
    try await Task.sleep(for: .milliseconds(18))
    scroll(.changed, dy: -13, at: point)
    try await waitFor("Two short upward pushes enter native full screen before lifting") { window.styleMask.contains(.fullScreen) }
    scroll(.ended, at: point)
    try await reset()

    // Two tiled windows of the same application. The left one owns keyboard focus when the right one is swiped.
    let left = NSWindow(contentRect: original, styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    left.isReleasedWhenClosed = false
    defer { left.close() }
    window.setFrame(rightTile, display: true)
    left.setFrame(CGRect(x: room.minX, y: room.minY, width: half, height: room.height), display: true)
    left.makeKeyAndOrderFront(nil)
    try await Task.sleep(for: .milliseconds(250))
    point = titlePoint()
    try startUp(at: point)
    try await waitFor("Filling the right tile brings it above the previously focused left window") {
        filled() && window.isMainWindow && (try? assertOwns(CGPoint(x: room.minX + half / 2, y: point.y + 80))) != nil
    }
    scroll(.ended, at: point)
    try await reset()

    window.setFrame(rightTile, display: true)
    left.makeKeyAndOrderFront(nil)
    try await Task.sleep(for: .milliseconds(300))
    point = titlePoint()
    try startUp(at: point)
    try await Task.sleep(for: .milliseconds(8))
    scroll(.changed, dy: -11, at: point)
    try await Task.sleep(for: .milliseconds(8))
    scroll(.changed, dy: -13, at: point)
    for _ in 0..<14 {
        try await Task.sleep(for: .milliseconds(12))
        scroll(.changed, dy: -12, at: point)
    }
    scroll(.ended, at: point)
    try await Task.sleep(for: .milliseconds(850))
    guard filled() else { throw GestureFailure("A single long, fast swipe on the right half must leave the window on the desktop.") }
    print("PASS A single long, fast swipe fills the right tile and preserves the desktop work area")
    point = titlePoint()
    try startUp(at: point)
    try await waitFor("The second swipe on that filled tile enters the green-button Space") { window.styleMask.contains(.fullScreen) }
    scroll(.ended, at: point)
    try await reset()
    left.orderOut(nil)

    window.setFrame(rightTile, display: true)
    let neighbor = Process()
    let program = URL(filePath: CommandLine.arguments[0]).standardizedFileURL
    neighbor.executableURL = program.pathExtension == "swift" ? URL(filePath: "/usr/bin/swift") : program
    neighbor.arguments = (program.pathExtension == "swift" ? [program.path] : []) + ["--neighbor"]
    try neighbor.run()
    defer { if neighbor.isRunning { neighbor.terminate() } }
    try await waitFor("A second test application is frontmost") { NSWorkspace.shared.frontmostApplication?.processIdentifier == neighbor.processIdentifier }
    point = titlePoint()
    try assertOwns(point, frontPID: neighbor.processIdentifier)
    scroll(.began, at: point)
    scroll(.changed, dy: -23, at: point)
    scroll(.ended, at: point)
    try await waitFor("Filling a background app’s right tile activates it above the other app") {
        filled() && (try? assertOwns(CGPoint(x: room.minX + half / 2, y: point.y + 80))) != nil
    }
    try await Task.sleep(for: .milliseconds(500))
    try assertOwns(CGPoint(x: room.minX + half / 2, y: point.y + 80))
    print("PASS The snapped window stays in front after the neighboring app finishes activation")
    if neighbor.isRunning { neighbor.terminate(); neighbor.waitUntilExit() }
    try await reset()

    window.setFrame(screen.visibleFrame, display: true)
    try await Task.sleep(for: .milliseconds(150))
    point = titlePoint()
    try startUp(at: point)
    try await waitFor("Up on an already-filled title bar enters native full screen") { window.styleMask.contains(.fullScreen) }
    scroll(.ended, at: point)
    try await reset()

    point = titlePoint()
    try assertOwns(point)
    scroll(.began, at: point)
    scroll(.changed, dy: 30, at: point)
    scroll(.ended, at: point)
    try await waitFor("Downward swipe minimizes the test window") { window.isMiniaturized }
    window.deminiaturize(nil)
    NSApp.activate(ignoringOtherApps: true)
    window.makeKeyAndOrderFront(nil)
    try await waitFor("The test window regains focus after minimizing") {
        !window.isMiniaturized && (try? assertOwns(titlePoint())) != nil
    }

    point = titlePoint()
    try assertOwns(point)
    let pinch: [(CGScrollPhase, NSEvent.Phase, Double)] = [(.began, .began, 0), (.changed, .changed, -0.45), (.ended, .ended, 0)]
    for (phase, nativePhase, amount) in pinch {
        let event = CGEvent(source: nil)!
        event.type = CGEventType(rawValue: UInt32(NSEvent.EventType.gesture.rawValue))!
        event.location = point
        event.flags = []
        event.setIntegerValueField(CGEventField(rawValue: 110)!, value: 8)
        event.setDoubleValueField(CGEventField(rawValue: 113)!, value: amount)
        event.setIntegerValueField(CGEventField(rawValue: 132)!, value: Int64(phase.rawValue))
        guard let native = NSEvent(cgEvent: event), native.type == .magnify, native.phase == nativePhase,
              abs(native.magnification - amount) < 0.001 else { throw GestureFailure("Could not construct the requested magnification event") }
        event.post(tap: .cghidEventTap)
        try await Task.sleep(for: .milliseconds(30))
    }
    try await waitFor("An inward pinch closes the test window") { !window.isVisible }
}

let app = NSApplication.shared
if CommandLine.arguments.contains("--neighbor") {
    app.setActivationPolicy(.regular)
    let room = NSScreen.main!.visibleFrame
    let left = NSWindow(contentRect: room, styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    left.title = "Notch neighboring app verification"
    left.setFrame(CGRect(x: room.minX, y: room.minY, width: floor(room.width / 2), height: room.height), display: true)
    left.makeKeyAndOrderFront(nil)
    app.activate(ignoringOtherApps: true)
    withExtendedLifetime(left) { app.run() }
} else {
    Task { @MainActor in
        do { try await verifyGestures(); exit(0) }
        catch { print("FAIL " + error.localizedDescription); exit(1) }
    }
    app.run()
}
