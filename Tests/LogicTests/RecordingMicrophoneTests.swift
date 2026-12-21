import XCTest
import CoreMedia
@testable import Logic

final class RecordingMicrophoneTests: XCTestCase {
    func testNewRecordingIgnoresLegacyMicPreference() throws {
        let suite = UUID().uuidString
        let settings = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { settings.removePersistentDomain(forName: suite) }
        Prefs.register(in: settings)
        settings.set(false, forKey: "mic")
        let offered = ["CAM", "MIC", "SOUND", "CLICKS"]
        XCTAssertEqual(Prefs.rememberedRecordingOptions(offered, in: settings), ["MIC", "SOUND", "CLICKS"])
        settings.set(false, forKey: Prefs.option("MIC"))
        XCTAssertEqual(Prefs.rememberedRecordingOptions(offered, in: settings), ["SOUND", "CLICKS"])
        settings.set(false, forKey: Prefs.option("SOUND"))
        XCTAssertEqual(Prefs.rememberedRecordingOptions(offered, in: settings), ["CLICKS"])
        settings.set(true, forKey: Prefs.option("MIC"))
        XCTAssertEqual(Prefs.rememberedRecordingOptions(offered, in: settings), ["MIC", "CLICKS"])
    }

    private func route(_ active: Set<String> = [], available: Set<String> = ["headset", "usb"], unknown: Bool = false, unidentified: Bool = false) -> RecordingMicrophone {
        RecordingMicrophone(defaultID: "headset", availableIDs: available, activeIDs: active, unknownActivity: unknown, unidentifiedInput: unidentified)
    }

    func testExplicitMicUsesCallsActualInputEvenWhenHeadsetIsDefault() {
        XCTAssertEqual(route(["usb"]).deviceID, "usb")
        XCTAssertEqual(route(["usb", "headset"]).deviceID, "headset")
        XCTAssertNil(route(["usb", "desk"], available: ["headset", "usb", "desk"]).deviceID)
    }

    func testUnresolvedCallInputDoesNotIdentifyAnUnrelatedMicAsShared() {
        XCTAssertNil(route(["usb"], available: ["headset"]).deviceID)
        XCTAssertNil(route(["unavailable"]).deviceID)
        XCTAssertNil(route(unidentified: true).deviceID)
        XCTAssertTrue(route(["usb"]).mayBeInUse)
    }

    func testIntentionalMicStillWorksWithoutProcessEnumeration() {
        XCTAssertEqual(route().deviceID, "headset")
        XCTAssertFalse(route().mayBeInUse)
        XCTAssertEqual(route(unknown: true).deviceID, "headset")
        XCTAssertTrue(route(unknown: true).mayBeInUse)
        XCTAssertNil(route(available: []).deviceID)
    }

    private func devices(_ preferred: String? = "airpods", live: Set<String> = [],
                         available: Set<String> = ["airpods", "mac", "phone"]) -> RecordingMicrophone {
        RecordingMicrophone(defaultID: preferred, availableIDs: available, activeIDs: live,
                            unknownActivity: false, unidentifiedInput: false, builtInID: "mac")
    }

    func testFallbackUsesOnlyCallDefaultOrInternalMic() {
        XCTAssertEqual(devices().recordingInputs, ["airpods", "mac"])
        XCTAssertEqual(devices(live: ["mac"]).recordingInputs, ["mac", "airpods"])
        XCTAssertEqual(devices(live: ["airpods"], available: ["mac", "phone"]).recordingInputs, ["mac"])
        XCTAssertEqual(devices(nil, available: ["phone"]).recordingInputs, [])
        XCTAssertEqual(devices("mac", live: ["gone"]).recordingInputs, ["mac"])
    }

    func testDisconnectWhileMacStillReportsOldDefaultThenReconnect() throws {
        var route = MicrophoneRoute()
        let headset = try XCTUnwrap(route.reconcile(devices()))
        XCTAssertTrue(route.accept(headset))
        let fallback = try XCTUnwrap(route.reconcile(devices(live: ["airpods"], available: ["mac", "phone"])))
        XCTAssertEqual(fallback.id, "mac")
        XCTAssertFalse(route.accept(headset))
        XCTAssertTrue(route.accept(fallback))
        XCTAssertNil(route.reconcile(devices("mac")))
        let replacement = try XCTUnwrap(route.reconcile(devices()))
        XCTAssertEqual(replacement.id, "airpods")
        XCTAssertTrue(route.accept(fallback), "Keep recording until the replacement sends its first buffer")
        XCTAssertTrue(route.accept(replacement))
        XCTAssertFalse(route.accept(fallback))
        XCTAssertFalse(route.accept(headset), "An old callback with the same hardware ID cannot take over")
    }

    func testCallMovesWhileDefaultDoesNotAndFailedSwitchKeepsWorkingAudio() throws {
        var route = MicrophoneRoute()
        let initial = try XCTUnwrap(route.reconcile(devices()))
        XCTAssertTrue(route.accept(initial))
        let call = try XCTUnwrap(route.reconcile(devices(live: ["mac"])))
        XCTAssertEqual(call.id, "mac")
        route.failed(call)
        XCTAssertTrue(route.accept(initial))
        XCTAssertNil(route.reconcile(devices(live: ["mac"])))
        XCTAssertFalse(route.accept(call))
    }

    func testNoCallbacksAtOpenAndStallAfterOpenFailOver() throws {
        for starts in [true, false] {
            var route = MicrophoneRoute()
            let now = ContinuousClock.now
            let first = try XCTUnwrap(route.reconcile(devices(), at: now))
            if starts { XCTAssertTrue(route.accept(first, at: now)) }
            let later = now + .seconds(starts ? 1 : 2)
            let next = try XCTUnwrap(route.reconcile(devices(), at: later))
            XCTAssertEqual(next.id, "mac")
            XCTAssertTrue(route.accept(next, at: later))
            XCTAssertFalse(route.accept(first, at: later))
            XCTAssertNil(route.reconcile(devices(), at: later))
        }
    }

    func testNoInputsThenSameDeviceReturnsAndRetriesAreBounded() throws {
        var route = MicrophoneRoute()
        let now = ContinuousClock.now
        let only = devices("mac", available: ["mac"])
        XCTAssertNil(route.reconcile(devices(nil, available: []), at: now))
        let initial = try XCTUnwrap(route.reconcile(only, at: now))
        route.failed(initial, at: now)
        XCTAssertNil(route.reconcile(only, at: now + .milliseconds(100)))
        let next = try XCTUnwrap(route.reconcile(only, at: now + .seconds(1)))
        XCTAssertFalse(route.accept(initial))
        XCTAssertTrue(route.accept(next))
        XCTAssertNil(route.reconcile(devices(nil, available: [])))
        XCTAssertFalse(route.accept(next))
        XCTAssertNotNil(route.reconcile(only))
    }

    func testNewDeviceClockPreservesSpacingAndRejectsStaleBuffers() {
        let now = CMTime(value: 30_000, timescale: 1)
        let duration = CMTime(value: 1, timescale: 50)
        var headset = MicrophoneClock()
        XCTAssertEqual(headset.hostTime(now - duration, duration: duration, now: now), now - duration)
        XCTAssertNil(headset.hostTime(now - duration, duration: duration, now: now))
        XCTAssertNil(headset.hostTime(now, duration: duration, now: now + CMTime(value: 1, timescale: 1)))
        var mac = MicrophoneClock()
        XCTAssertEqual(mac.hostTime(.zero, duration: duration, now: now), now - duration)
        XCTAssertEqual(mac.hostTime(duration, duration: duration, now: now + duration), now)
        XCTAssertNil(mac.hostTime(.invalid, duration: duration, now: now))
    }

    func testComputerAudioRetriesAreBoundedAndSilentPCMIsHealthy() {
        var levels = RecordingLevels()
        let now = levels.start
        XCTAssertFalse(levels.retryComputerAudio(at: now + .seconds(2)))
        XCTAssertTrue(levels.retryComputerAudio(at: now + .seconds(4)))
        XCTAssertFalse(levels.retryComputerAudio(at: now + .seconds(5)))
        levels.computer.observe(0, at: now + .seconds(9))
        XCTAssertFalse(levels.retryComputerAudio(at: now + .seconds(10)))
        XCTAssertTrue(levels.retryComputerAudio(at: now + .seconds(13)))
    }

    func testSeparateMetersWarnOnMissingBuffersAndDigitalSilence() {
        var levels = RecordingLevels()
        let now = levels.start
        levels.microphone.observe(0.2, at: now)
        levels.computer.observe(0.9, at: now)
        let first = levels.read(at: now)
        XCTAssertEqual(first.mic.peak, 0.2)
        XCTAssertEqual(first.mac.peak, 0.9)
        levels.computer.observe(0.7, at: now + .seconds(2))
        let stalled = levels.read(at: now + .seconds(2))
        XCTAssertEqual(stalled.mic.state, .missing)
        XCTAssertEqual(stalled.mic.peak, 0)
        XCTAssertEqual(stalled.mac.state, .live)
        levels.microphone.observe(0, at: now + .seconds(6))
        let muted = levels.read(at: now + .seconds(6))
        XCTAssertEqual(muted.mic.state, .silent)
        XCTAssertEqual(muted.mac.state, .missing)
        levels.microphone.observe(0.04, at: now + .seconds(7))
        XCTAssertEqual(levels.read(at: now + .seconds(7)).mic.state, .live)
    }
}
