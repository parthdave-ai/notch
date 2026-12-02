import XCTest
import ScreenCaptureKit
@testable import Logic

final class RecordingMicrophoneTests: XCTestCase {
    func testNewRecordingIgnoresLegacyMicPreference() throws {
        let suite = UUID().uuidString
        let settings = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { settings.removePersistentDomain(forName: suite) }
        for name in ["CAM", "MIC", "SOUND", "CLICKS"] { settings.set(true, forKey: Prefs.option(name)) }
        XCTAssertEqual(Prefs.rememberedRecordingOptions(["CAM", "MIC", "SOUND", "CLICKS"], in: settings), ["CAM", "SOUND", "CLICKS"])
        XCTAssertEqual(Prefs.rememberedRecordingOptions(["MIC", "SOUND"], in: settings), ["SOUND"])
    }

    private func route(_ active: Set<String> = [], available: Set<String> = ["headset", "usb"], unknown: Bool = false, unidentified: Bool = false) -> RecordingMicrophone {
        RecordingMicrophone(defaultID: "headset", availableIDs: available, activeIDs: active, unknownActivity: unknown, unidentifiedInput: unidentified)
    }

    func testExplicitMicUsesCallsActualInputEvenWhenHeadsetIsDefault() {
        XCTAssertEqual(route(["usb"]).deviceID, "usb")
        XCTAssertEqual(route(["usb", "headset"]).deviceID, "headset")
        XCTAssertNil(route(["usb", "desk"], available: ["headset", "usb", "desk"]).deviceID)
    }

    func testKnownBusyMicNeverFallsBackToUnrelatedDefault() {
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

    @available(macOS 15, *)
    func testStreamConfigurationPreservesSystemAudioAndOnlyOpensExplicitInput() throws {
        let stream = SCStreamConfiguration()
        stream.capturesAudio = true
        try RecordingMicrophone.configure(stream, enabled: false) {
            XCTFail("System audio alone must never query the microphone")
            return route()
        }
        XCTAssertTrue(stream.capturesAudio)
        XCTAssertFalse(stream.captureMicrophone)
        XCTAssertNil(stream.microphoneCaptureDeviceID)
        try RecordingMicrophone.configure(stream, enabled: true) { route(["usb"]) }
        XCTAssertTrue(stream.captureMicrophone)
        XCTAssertEqual(stream.microphoneCaptureDeviceID, "usb")
        XCTAssertTrue(stream.capturesAudio)
        XCTAssertThrowsError(try RecordingMicrophone.configure(stream, enabled: true) { route(["exclusive"]) })
        XCTAssertFalse(stream.captureMicrophone)
        XCTAssertNil(stream.microphoneCaptureDeviceID)
    }
}
