import AVFoundation
import CoreAudio

/// Only the mic changes when a headset goes away. ScreenCaptureKit continues delivering
/// the screen and computer audio, and the writer and its timeline stay open.
final class MicrophoneCapture: @unchecked Sendable {
    protocol Input {
        var attempt: MicrophoneRoute.Attempt { get }
        func start(on queue: DispatchQueue, receive: @escaping (CMSampleBuffer, String) -> Void) throws
        func stop()
    }

    private let current: () -> RecordingMicrophone
    private let open: (MicrophoneRoute.Attempt) -> Input
    private let control = DispatchQueue(label: "notch.recording.input", qos: .userInitiated)
    private let samples: DispatchQueue
    private let deliver: (CMSampleBuffer, String?) -> Void
    private var route = MicrophoneRoute()  // accessed only on samples
    private var devices = [UUID: Input]() // from here down, owned by control
    private var timer: DispatchSourceTimer?
    private var observers: [NSObjectProtocol] = []
    private var inputChange: AudioObjectPropertyListenerBlock?
    private var property = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
        mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)

    init(samples: DispatchQueue, current: @escaping () -> RecordingMicrophone = RecordingMicrophone.current,
         open: @escaping (MicrophoneRoute.Attempt) -> Input = Device.init,
         deliver: @escaping (CMSampleBuffer, String?) -> Void) {
        self.current = current
        self.open = open
        self.samples = samples
        self.deliver = deliver
    }

    func start() {
        control.async { [self] in
            let timer = DispatchSource.makeTimerSource(queue: control)
            self.timer = timer
            // Also covers a call changing its own input without changing the system default,
            // and devices that stop emitting buffers without sending a disconnect.
            timer.schedule(deadline: .now(), repeating: .milliseconds(500), leeway: .milliseconds(50))
            timer.setEventHandler { [weak self] in self?.check() }
            for name in [AVCaptureDevice.wasConnectedNotification, AVCaptureDevice.wasDisconnectedNotification,
                         AVCaptureSession.runtimeErrorNotification, AVCaptureSession.interruptionEndedNotification] {
                observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                    self?.requestCheck()
                })
            }
            let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.check() }
            if AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &property, control, listener) == noErr {
                inputChange = listener
            }
            timer.resume()
        }
    }

    private func requestCheck() {
        control.async { [weak self] in self?.check() }
    }

    private func check() {
        guard timer != nil else { return }
        let snapshot = current()
        let (next, state) = samples.sync {
            let next = route.reconcile(snapshot)
            return (next, route)
        }
        let retired = devices.values.filter { !state.owns($0.attempt) }
        for device in retired {
            devices[device.attempt.token] = nil
            device.stop()
        }
        guard let next else { return }
        let device = open(next)
        devices[next.token] = device
        do {
            try device.start(on: samples) { [weak self] buffer, name in
                guard let self else { return }
                let changed = self.route.pending == next
                guard self.route.accept(next) else { return }
                self.deliver(buffer, changed ? name : nil)
                if changed { self.requestCheck() }
            }
        } catch {
            samples.sync { route.failed(next) }
            device.stop()
            devices[next.token] = nil
            requestCheck()
        }
    }

    func stop() async {
        await withCheckedContinuation { done in
            control.async { [self] in
                timer?.cancel()
                timer = nil
                observers.forEach(NotificationCenter.default.removeObserver)
                observers = []
                if let inputChange {
                    AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &property, control, inputChange)
                    self.inputChange = nil
                }
                samples.sync { route = MicrophoneRoute() }
                for device in devices.values { device.stop() }
                devices = [:]
                done.resume()
            }
        }
    }

    private final class Device: NSObject, Input, AVCaptureAudioDataOutputSampleBufferDelegate {
        let attempt: MicrophoneRoute.Attempt
        private let session = AVCaptureSession()
        private let output = AVCaptureAudioDataOutput()
        private var receive: ((CMSampleBuffer, String) -> Void)?
        private var name = ""
        private var clock = MicrophoneClock()

        init(attempt: MicrophoneRoute.Attempt) { self.attempt = attempt }

        func start(on queue: DispatchQueue, receive: @escaping (CMSampleBuffer, String) -> Void) throws {
            guard let device = AVCaptureDevice(uniqueID: attempt.id) else { throw RecordingMicrophone.Unavailable() }
            let input = try AVCaptureDeviceInput(device: device)
            guard session.canAddInput(input) else { throw RecordingMicrophone.Unavailable() }
            session.addInput(input)
            guard session.canAddOutput(output) else { throw RecordingMicrophone.Unavailable() }
            // Even a mic-only writer sees a stable format across Bluetooth, USB and built-in inputs.
            output.audioSettings = [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 1,
                AVLinearPCMIsFloatKey: true, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsNonInterleaved: false
            ]
            session.addOutput(output)
            self.receive = receive
            name = device.localizedName
            output.setSampleBufferDelegate(self, queue: queue)
            session.startRunning()
            if !session.isRunning { throw RecordingMicrophone.Unavailable() }
        }

        func stop() {
            output.setSampleBufferDelegate(nil, queue: nil)
            session.stopRunning()
        }

        func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
            guard sample.isValid, sample.dataReadiness == .ready, sample.numSamples > 0, sample.dataBuffer != nil,
                  sample.formatDescription?.audioStreamBasicDescription?.mFormatID == kAudioFormatLinearPCM,
                  sample.presentationTimeStamp.isNumeric else { return }
            let host = CMClockGetHostTimeClock()
            let stamp = sample.presentationTimeStamp
            let converted = session.synchronizationClock.map { CMSyncConvertTime(stamp, from: $0, to: host) } ?? stamp
            guard let time = clock.hostTime(converted.isNumeric ? converted : stamp, duration: sample.duration,
                                            now: CMClockGetTime(host)) else { return }
            let offset = time - sample.presentationTimeStamp
            guard let aligned = try? CMSampleBuffer(copying: sample, withNewTiming: sample.sampleTimingInfos().map({
                CMSampleTimingInfo(duration: $0.duration, presentationTimeStamp: $0.presentationTimeStamp + offset, decodeTimeStamp: .invalid)
            })) else { return }
            receive?(aligned, name)
        }
    }
}
