import AVFoundation
import Testing
@testable import Logic

@Test @MainActor func cameraStatusFollowsOnlyTheVisibleSessionThroughInterruptionAndClose() {
    let session = AVCaptureSession(), second = AVCaptureSession()
    var firstStates: [CameraStatus.State] = [], secondStates: [CameraStatus.State] = []
    let firstStatus = CameraStatus(session: session) { firstStates.append($0) }
    let secondStatus = CameraStatus(session: second) { secondStates.append($0) }
    let center = NotificationCenter.default
    for name in [AVCaptureSession.didStartRunningNotification, AVCaptureSession.wasInterruptedNotification,
                 AVCaptureSession.didStartRunningNotification, AVCaptureSession.runtimeErrorNotification] {
        center.post(name: name, object: session)
    }
    #expect(firstStates == [.ready, .unavailable, .ready, .unavailable])
    #expect(secondStates.isEmpty)
    firstStatus.close()
    center.post(name: AVCaptureSession.didStopRunningNotification, object: session)
    firstStatus.update(.permissionDenied) // the old session's authorization completed after closing
    #expect(firstStates.count == 4)
    center.post(name: AVCaptureSession.didStartRunningNotification, object: second)
    #expect(secondStates == [.ready])
    secondStatus.close()
}
