import AppKit
import Testing
@testable import Logic

@MainActor private final class PracticeSession {
    var earlyFills = 0
    var starts = 0
    var cancels = 0
    var preview: Place?
    var placements: [Place?] = []
    var contacts: [CGPoint] = []
    let selectedLesson: Bool
    lazy var view: PracticeSurface.GestureView = {
        let surface = PracticeSurface(titleBar: CGRect(x: 20, y: 10, width: 80, height: 22),
                                      initiallyArmed: selectedLesson, filledDuringSwipe: { [unowned self] in earlyFills += 1 }, started: { [unowned self] _ in starts += 1 },
                                      moved: { [unowned self] in preview = $0; contacts = $1 },
                                      finished: { [unowned self] in placements.append($0) }, cancelled: { [unowned self] in cancels += 1 })
        let view = PracticeSurface.GestureView(surface)
        view.frame = CGRect(x: 0, y: 0, width: 200, height: 130)
        return view
    }()

    init(selectedLesson: Bool = false) { self.selectedLesson = selectedLesson }

    @discardableResult func send(_ type: NSEvent.EventType, x: CGFloat, y: CGFloat) -> Bool {
        let point = view.convert(CGPoint(x: x, y: y), to: nil)
        let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 1, windowNumber: 0,
                                       context: nil, eventNumber: 0, clickCount: 1, pressure: 0)!
        return view.handle(event, as: type)
    }

    func scroll(_ phase: CGScrollPhase? = nil, momentum: CGMomentumScrollPhase = .none, upward: Int32? = nil, at time: Double? = nil) -> Bool {
        let point = view.convert(CGPoint(x: 50, y: 19), to: nil)
        let reference = NSEvent.mouseEvent(with: .mouseMoved, location: point, modifierFlags: [], timestamp: 1,
                                           windowNumber: 0, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!
        let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: 10, wheel2: 0, wheel3: 0)!
        if let distance = upward {
            let sign = NSEvent(cgEvent: cg)!.isDirectionInvertedFromDevice ? -1.0 : 1.0
            cg.setDoubleValueField(.scrollWheelEventPointDeltaAxis1, value: sign * Double(distance))
        }
        if let time { cg.timestamp = UInt64(time * 1_000_000_000) }
        cg.location = reference.cgEvent!.location
        cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(phase?.rawValue ?? 0))
        cg.setIntegerValueField(.scrollWheelEventMomentumPhase, value: Int64(momentum.rawValue))
        return view.handle(NSEvent(cgEvent: cg)!, as: .scrollWheel)
    }
}

@Test @MainActor func clickArmsPracticeAndASecondClickCommitsTheHover() {
    let session = PracticeSession()
    #expect(!session.send(.mouseMoved, x: 80, y: 75))
    #expect(session.send(.leftMouseDown, x: 80, y: 75))
    #expect(session.starts == 1 && session.contacts.count == 2)
    #expect(session.send(.leftMouseUp, x: 80, y: 75))
    #expect(session.placements.isEmpty)
    let still = session.contacts
    session.send(.mouseMoved, x: 83, y: 77)
    #expect(session.contacts != still && session.preview == nil)
    session.send(.mouseMoved, x: 110, y: 104)
    #expect(session.preview == .lowRight && session.placements.isEmpty)
    session.send(.leftMouseDown, x: 110, y: 104)
    #expect(session.send(.leftMouseUp, x: 110, y: 104))
    #expect(session.placements == [.lowRight])
    #expect(!session.send(.mouseMoved, x: 60, y: 55))
}

@Test @MainActor func selectedLessonStartsOnEntryAndLeavingCancelsPractice() {
    let session = PracticeSession(selectedLesson: true)
    #expect(!session.send(.mouseMoved, x: -12, y: 12))
    session.send(.mouseMoved, x: 90, y: 52)
    #expect(session.preview == nil && session.starts == 1)
    session.send(.mouseMoved, x: 50, y: 52)
    #expect(session.preview == .left)
    #expect(!session.send(.mouseMoved, x: -1, y: 52))
    #expect(session.cancels == 1 && session.placements.isEmpty)
    #expect(!session.send(.mouseMoved, x: 40, y: 52))
    #expect(!session.send(.leftMouseDown, x: 205, y: 52))
}

@Test @MainActor func aPracticeDragStillCommitsOnRelease() {
    let session = PracticeSession()
    session.send(.leftMouseDown, x: 50, y: 20)
    session.send(.leftMouseDragged, x: 90, y: 20)
    session.send(.leftMouseUp, x: 90, y: 20)
    #expect(session.placements == [.right])
    #expect(!session.send(.mouseMoved, x: 40, y: 20))
}

@Test @MainActor func secondClickUsesItsLocationWhenMouseMovesWereCoalesced() {
    let session = PracticeSession()
    session.send(.leftMouseDown, x: 100, y: 60)
    session.send(.leftMouseUp, x: 100, y: 60)
    session.send(.leftMouseDown, x: 65, y: 60)
    session.send(.leftMouseUp, x: 65, y: 60)
    #expect(session.placements == [.left])
}

@Test @MainActor func releasingADragOutsideThePracticeDesktopCancelsIt() {
    let session = PracticeSession()
    session.send(.leftMouseDown, x: 100, y: 60)
    session.send(.leftMouseDragged, x: 155, y: 60)
    #expect(session.preview == .right)
    #expect(session.send(.leftMouseUp, x: 210, y: 60))
    #expect(session.cancels == 1 && session.placements.isEmpty)
    #expect(!session.send(.mouseMoved, x: 105, y: 60))
}

@Test @MainActor func nativeWheelKeepsItsMomentumAfterAnInterruptedPracticeScroll() {
    let session = PracticeSession()
    #expect(session.scroll(.began))
    #expect(session.scroll(.ended))
    #expect(session.scroll(momentum: .begin))
    // The practice gesture lost its final momentum event. A new physical wheel movement takes ownership.
    #expect(!session.scroll())
    #expect(!session.scroll(momentum: .begin))
}

@Test @MainActor func secondUpwardPushEntersFullScreenOnceBeforeLift() {
    let session = PracticeSession()
    #expect(session.scroll(.began, upward: 36, at: 1))
    #expect(session.preview == .fill && session.earlyFills == 1 && session.placements.isEmpty)
    for n in 1...8 { #expect(session.scroll(.changed, upward: 8, at: 1 + 0.025 * Double(n))) }
    #expect(session.preview == .fill && session.earlyFills == 1 && session.placements.isEmpty)
    #expect(session.scroll(.changed, upward: 0, at: 1.35))
    #expect(session.placements.isEmpty)
    #expect(session.scroll(.changed, upward: 20, at: 1.4))
    #expect(session.placements == [.full])
    #expect(session.scroll(.changed, upward: -25, at: 5))
    #expect(session.scroll(.ended, upward: 0, at: 6))
    #expect(session.scroll(momentum: .begin))
    #expect(session.scroll(momentum: .end))
    #expect(session.placements == [.full])
    #expect(session.scroll(.began, upward: 36, at: 7))
    #expect(session.scroll(.ended, upward: 0, at: 7.05))
    #expect(session.placements == [.full, .fill])
}
