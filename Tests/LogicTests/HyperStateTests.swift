import CoreGraphics
import Testing
@testable import Logic

// HyperState.swift: pure state machine for Caps Lock as a hyper key, including stuck-key recovery
// when an F18 key-up is dropped (even while the user continues typing!) and the circuit breaker for
// repeated tapDisabledByTimeout events.

private let f18: Int64 = 79
private let keyD: Int64 = 2
private let keyA: Int64 = 0

@Test func normalHyperKeyPressAndRelease() {
    var state = HyperState()
    #expect(state.handle(type: .keyDown, keyCode: keyA, f18KeyCode: f18, now: 1) == .pass)
    #expect(state.handle(type: .keyDown, keyCode: f18, f18KeyCode: f18, now: 2) == .swallow)
    #expect(state.held)
    #expect(state.handle(type: .keyDown, keyCode: keyD, f18KeyCode: f18, now: 2.1) == .addHyper)
    #expect(state.handle(type: .keyUp, keyCode: keyD, f18KeyCode: f18, now: 2.2) == .addHyper)
    #expect(state.handle(type: .keyUp, keyCode: f18, f18KeyCode: f18, now: 2.3) == .swallow)
    #expect(!state.held)
    #expect(state.handle(type: .keyDown, keyCode: keyA, f18KeyCode: f18, now: 2.4) == .pass)
}

@Test func holdWatchUsesLastHardwareRepeatAndExpiresSilentHolds() {
    var state = HyperState()
    _ = state.handle(type: .keyDown, keyCode: f18, f18KeyCode: f18, now: 0)
    _ = state.handle(type: .keyDown, keyCode: f18, f18KeyCode: f18, now: 3)
    state.expireHold(now: 4.1, secureInput: false)
    #expect(state.held)
    state.expireHold(now: 6.6, secureInput: false)
    #expect(!state.held)
    _ = state.handle(type: .keyDown, keyCode: f18, f18KeyCode: f18, now: 7)
    state.expireHold(now: 7.1, secureInput: true)
    #expect(!state.held)
}

@Test func restoringHyperKeyRespectsExistingAndExternallyEditedMappings() throws {
    let destination = "HIDKeyboardModifierMappingDst"
    let source = CapsLockMapping.source
    let capsToEscape = [source: CapsLockMapping.caps, destination: 0x7_0000_0029]
    let capsToControl = [source: CapsLockMapping.caps, destination: 0x7_0000_00E0]
    let other = [source: 0x7_0000_00E6, destination: 0x7_0000_00E7]

    #expect(CapsLockMapping.enabling(in: [other, CapsLockMapping.hyper]) == nil)
    let edit = try #require(CapsLockMapping.enabling(in: [other, capsToEscape]))
    #expect(edit.original == [capsToEscape])
    #expect(edit.updated == [other, CapsLockMapping.hyper])
    #expect(CapsLockMapping.restoring(edit.original, in: edit.updated) == [other, capsToEscape])
    #expect(CapsLockMapping.restoring(edit.original, in: [other, capsToControl]) == nil)
    #expect(CapsLockMapping.restoring(edit.original, in: edit.updated + [capsToControl]) == [other, capsToControl])
    #expect(CapsLockMapping.restoring([], in: edit.updated) == [other])

    // A HID reset can clear the keyboard's live Caps Lock entry before the scheduled repair.
    let afterWake = try #require(CapsLockMapping.enabling(in: [other], saved: edit.original))
    #expect(CapsLockMapping.restoring(afterWake.original, in: afterWake.updated) == [other, capsToEscape])
    let afterExternalEdit = try #require(CapsLockMapping.enabling(in: [other, capsToControl], saved: edit.original))
    #expect(CapsLockMapping.restoring(afterExternalEdit.original, in: afterExternalEdit.updated) == [other, capsToControl])
}

@Test func secureInputAndContinuousTypingRecoverFromMissedF18KeyUp() {
    var state = HyperState()
    // Caps Lock pressed, then a shortcut opens a password field (Secure Input turns on and eats F18 keyUp).
    #expect(state.handle(type: .keyDown, keyCode: f18, f18KeyCode: f18, now: 1) == .swallow)
    #expect(state.held)
    #expect(state.handle(type: .keyDown, keyCode: keyA, f18KeyCode: f18, now: 1.5, secureInput: true) == .pass)
    #expect(!state.held)
    #expect(state.handle(type: .keyDown, keyCode: f18, f18KeyCode: f18, now: 1.8, secureInput: true) == .swallow)
    #expect(!state.held)

    // Even if F18 keyUp is lost without Secure Input AND the user keeps typing every half-second,
    // non-F18 keys never extend `lastF18`, so normal typing comes back automatically past maxIdleHold.
    #expect(state.handle(type: .keyDown, keyCode: f18, f18KeyCode: f18, now: 10) == .swallow)
    #expect(state.held)
    #expect(state.handle(type: .keyDown, keyCode: keyA, f18KeyCode: f18, now: 11.0) == .addHyper)
    #expect(state.handle(type: .keyDown, keyCode: keyA, f18KeyCode: f18, now: 12.0) == .addHyper)
    #expect(state.handle(type: .keyDown, keyCode: keyA, f18KeyCode: f18, now: 13.0) == .addHyper)
    #expect(state.handle(type: .keyDown, keyCode: keyA, f18KeyCode: f18, now: 10 + HyperState.maxIdleHold + 0.1) == .pass)
    #expect(!state.held)

    // Hardware auto-repeat F18 keyDowns while physically holding Caps Lock keep `held` alive cleanly.
    #expect(state.handle(type: .keyDown, keyCode: f18, f18KeyCode: f18, now: 20) == .swallow)
    #expect(state.handle(type: .keyDown, keyCode: f18, f18KeyCode: f18, now: 23) == .swallow)
    #expect(state.handle(type: .keyDown, keyCode: keyD, f18KeyCode: f18, now: 25) == .addHyper)
    #expect(state.handle(type: .keyUp, keyCode: f18, f18KeyCode: f18, now: 25.1) == .swallow)
    #expect(!state.held)
}

@Test func tapDisabledClearsHeldAndCircuitBreakerStopsFreezeLoops() {
    var state = HyperState()
    #expect(state.handle(type: .keyDown, keyCode: f18, f18KeyCode: f18, now: 1) == .swallow)
    #expect(state.handle(type: .tapDisabledByUserInput, keyCode: -1, f18KeyCode: f18, now: 2) == .pass)
    #expect(!state.held)
    #expect(state.handle(type: .keyDown, keyCode: f18, f18KeyCode: f18, now: 3) == .swallow)
    #expect(state.handle(type: .tapDisabledByTimeout, keyCode: -1, f18KeyCode: f18, now: 4) == .pass)
    #expect(!state.held)

    let recovery = TapRecovery()
    var reenables = 0
    func timeout(_ now: Double) -> TapRecovery.Result { recovery.timedOut(at: now) { reenables += 1 } }
    #expect(recovery.start(explicit: false))
    #expect(recovery.requested)
    for i in 1...TapRecovery.maxTimeouts { #expect(timeout(Double(i)) == .retried) }
    #expect(timeout(5) == .tripped)
    #expect(!recovery.requested)
    recovery.stop()
    #expect(!recovery.start(explicit: false))
    #expect(timeout(40) == .ignored)
    #expect(reenables == TapRecovery.maxTimeouts)
    #expect(recovery.start(explicit: true))
    #expect(timeout(6) == .retried)
    for i in 1...TapRecovery.maxTimeouts { #expect(timeout(30 + Double(i)) == .retried) }
    recovery.stop()
    #expect(timeout(35) == .ignored)
    #expect(!recovery.requested)
}
