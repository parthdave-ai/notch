import SwiftUI
import AVFoundation

/// Live camera picture, flipped like a mirror. The camera runs from the moment this view is made until `stop`.
final class Camera: NSView {
    typealias State = CameraStatus.State
    private let session: AVCaptureSession
    private let status: CameraStatus
    private let queue = DispatchQueue(label: "notch.camera")   // starting and stopping block, so they happen here, in order
    private var stopped = false

    init(onState: @escaping (State) -> Void = { _ in }) {
        let captureSession = AVCaptureSession()
        session = captureSession
        status = CameraStatus(session: captureSession, receive: onState)
        super.init(frame: .zero)
        let preview = AVCaptureVideoPreviewLayer(session: session)
        preview.videoGravity = .resizeAspectFill
        layer = preview
        wantsLayer = true

        // The first use shows the macOS camera prompt.
        AVCaptureDevice.requestAccess(for: .video) { [weak self] allowed in
            guard let self else { return }
            self.queue.async {
                guard !self.stopped else { return }
                guard allowed else { return DispatchQueue.main.async { self.status.update(.permissionDenied) } }
                guard let device = AVCaptureDevice.default(for: .video) else { return DispatchQueue.main.async { self.status.update(.unavailable) } }
                do {
                    let input = try AVCaptureDeviceInput(device: device)
                    guard self.session.canAddInput(input) else { return DispatchQueue.main.async { self.status.update(.unavailable) } }
                    self.session.addInput(input)
                } catch {
                    Log.failed(.panel, "the camera would not open", error: error)
                    return DispatchQueue.main.async { self.status.update(.unavailable) }
                }
                self.session.startRunning()
                guard self.session.isRunning else {
                    Log.failed(.panel, "the camera would not start")
                    return DispatchQueue.main.async { self.status.update(.unavailable) }
                }
                DispatchQueue.main.async {
                    if let connection = preview.connection, connection.isVideoMirroringSupported {
                        connection.automaticallyAdjustsVideoMirroring = false
                        connection.isVideoMirrored = true
                    }
                }
            }
        }
    }
    required init?(coder _: NSCoder) { nil }

    func stop() {
        status.close()
        queue.async { [self] in
            stopped = true
            session.stopRunning()
        }
    }
}

/// The camera as a part of the panel. It runs only while this view is on screen.
struct Mirror: View {
    @State private var state = Camera.State.starting

    var body: some View {
        Preview(state: $state)
            .overlay {
                switch state {
                case .ready: EmptyView()
                case .starting: caption(Text("OPENING CAMERA…"))
                case .unavailable: caption(Text("CAMERA UNAVAILABLE"))
                case .permissionDenied:
                    VStack(spacing: 10) {
                        caption(Text("CAMERA ACCESS IS OFF"))
                        Button("Open Camera Settings") { Permissions.openSettings(for: .camera) }
                            .controlSize(.small)
                    }
                }
            }
    }

    private struct Preview: NSViewRepresentable {
        @Binding var state: Camera.State
        func makeNSView(context: Context) -> Camera { Camera { state = $0 } }
        func updateNSView(_: Camera, context: Context) {}
        static func dismantleNSView(_ camera: Camera, coordinator: ()) { camera.stop() }
    }
}
