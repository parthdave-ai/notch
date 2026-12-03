import AVFoundation

/// Delivers camera state to the mirror while its view owns the session. AVFoundation may
/// interrupt or stop a session long after startRunning() succeeds.
@MainActor final class CameraStatus {
    enum State { case starting, ready, permissionDenied, unavailable }
    private var receive: ((State) -> Void)?
    private var observers: [NSObjectProtocol] = []

    init(session: AVCaptureSession, receive: @escaping (State) -> Void) {
        self.receive = receive
        let center = NotificationCenter.default
        for (name, state) in [(AVCaptureSession.didStartRunningNotification, State.ready),
                              (AVCaptureSession.didStopRunningNotification, .unavailable),
                              (AVCaptureSession.wasInterruptedNotification, .unavailable),
                              (AVCaptureSession.runtimeErrorNotification, .unavailable)] {
            observers.append(center.addObserver(forName: name, object: session, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.update(state) }
            })
        }
        observers.append(center.addObserver(forName: AVCaptureSession.interruptionEndedNotification,
                                            object: session, queue: .main) { [weak self] note in
            let running = (note.object as? AVCaptureSession)?.isRunning == true
            MainActor.assumeIsolated { self?.update(running ? .ready : .starting) }
        })
    }

    func update(_ state: State) { receive?(state) }

    func close() {
        receive = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
    }

    deinit { observers.forEach(NotificationCenter.default.removeObserver) }
}
