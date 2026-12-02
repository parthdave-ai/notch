import AVFoundation
import VideoToolbox

enum RecordingEncoderFailure {
    /// AVAssetWriter can wrap a VideoToolbox status in an otherwise generic AVFoundation error.
    static func message(for failure: Error) -> String {
        var error: NSError? = failure as NSError
        var missingEncoder = false
        while let cause = error {
            if cause.domain == AVFoundationErrorDomain {
                if cause.code == AVError.Code.encoderTemporarilyUnavailable.rawValue { return "ENCODER BUSY · RETRY" }
                if cause.code == AVError.Code.encoderNotFound.rawValue { missingEncoder = true }
            }
            if cause.domain == NSOSStatusErrorDomain {
                if cause.code == Int(kVTVideoEncoderNotAvailableNowErr) { return "ENCODER BUSY · RETRY" }
                if cause.code == Int(kVTCouldNotFindVideoEncoderErr) { missingEncoder = true }
            }
            error = cause.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return missingEncoder ? "ENCODER UNAVAILABLE" : "REC FAILED"
    }
}
