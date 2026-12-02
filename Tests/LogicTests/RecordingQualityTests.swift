import AVFoundation
import ScreenCaptureKit
import Testing
import VideoToolbox
@testable import Logic

@Test func recordingQualityFitsTheEntireRegionAtRetinaAndExternalDisplayScales() {
    func check(_ quality: RecordingQuality, _ rect: CGRect, scale: Int, width: Int, height: Int) {
        let config = SCStreamConfiguration()
        config.sourceRect = rect
        config.width = Int(rect.width) * scale
        config.height = Int(rect.height) * scale
        quality.sizeOutput(config)
        #expect(config.sourceRect == rect)
        #expect(config.width == width)
        #expect(config.height == height)
    }
    let retina = CGRect(x: 0, y: 0, width: 1728, height: 1117)
    check(.small, retina, scale: 2, width: 1112, height: 720)
    check(.balanced, retina, scale: 2, width: 1670, height: 1080)
    check(.sharp, retina, scale: 2, width: 3456, height: 2234)
    check(.small, CGRect(x: 154, y: 11, width: 1080, height: 1920), scale: 2, width: 720, height: 1280)
    check(.balanced, CGRect(x: 61, y: 19, width: 3840, height: 1080), scale: 1, width: 1920, height: 540)
    for quality in RecordingQuality.allCases {
        check(quality, CGRect(x: 91, y: 23, width: 385, height: 639), scale: 1, width: 384, height: 638)
    }
    #expect(RecordingQuality(saved: "SMALL") == .small)
    #expect(RecordingQuality(saved: nil) == .balanced)
    #expect(RecordingQuality(saved: "unknown") == .balanced)
}

@Test func recordingRecognizesTemporaryEncoderContentionAtEitherErrorLayer() {
    let busy = NSError(domain: NSOSStatusErrorDomain, code: Int(kVTVideoEncoderNotAvailableNowErr))
    let wrapped = NSError(domain: AVFoundationErrorDomain, code: AVError.Code.unknown.rawValue,
                          userInfo: [NSUnderlyingErrorKey: busy])
    #expect(RecordingEncoderFailure.message(for: wrapped) == "ENCODER BUSY · RETRY")
    let unavailable = NSError(domain: AVFoundationErrorDomain, code: AVError.Code.encoderNotFound.rawValue,
                              userInfo: [NSUnderlyingErrorKey: busy])
    #expect(RecordingEncoderFailure.message(for: unavailable) == "ENCODER BUSY · RETRY")
    #expect(RecordingEncoderFailure.message(for: AVError(.encoderTemporarilyUnavailable)) == "ENCODER BUSY · RETRY")
    #expect(RecordingEncoderFailure.message(for: AVError(.encoderNotFound)) == "ENCODER UNAVAILABLE")
    #expect(RecordingEncoderFailure.message(for: CocoaError(.fileWriteOutOfSpace)) == "REC FAILED")
    #expect(RecordingEncoderFailure.message(for: NSError(domain: NSCocoaErrorDomain, code: busy.code)) == "REC FAILED")
}
