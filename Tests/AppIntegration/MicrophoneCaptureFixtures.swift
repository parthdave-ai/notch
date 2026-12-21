import AVFoundation
import os

/// Exercise the production listener, watchdog and teardown without opening hardware.
enum MicrophoneCaptureFixtures {
    private final class Probe: MicrophoneCapture.Input {
        let attempt: MicrophoneRoute.Attempt
        let stops: OSAllocatedUnfairLock<[UUID]>
        let late: OSAllocatedUnfairLock<(() -> Void)?>
        init(_ attempt: MicrophoneRoute.Attempt, stops: OSAllocatedUnfairLock<[UUID]>, late: OSAllocatedUnfairLock<(() -> Void)?>) {
            self.attempt = attempt
            self.stops = stops
            self.late = late
        }

        func start(on queue: DispatchQueue, receive: @escaping (CMSampleBuffer, String) -> Void) throws {
            let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 1, interleaved: true)!
            let sample = try CallAudio.sample([Float](repeating: 0.2, count: 960), format: format, at: CMClockGetTime(CMClockGetHostTimeClock()))
            let id = attempt.id
            let send = { queue.async { receive(sample, id) } }
            late.withLockUnchecked { $0 = send }
            send()  // A single buffer followed by a stall, even though the device stays connected.
        }

        func stop() { stops.withLock { $0.append(attempt.token) } }
    }

    static func verify() async throws {
        let samples = DispatchQueue(label: "test.recording.samples")
        let stops = OSAllocatedUnfairLock(initialState: [UUID]())
        let late = OSAllocatedUnfairLock<(() -> Void)?>(uncheckedState: nil)
        let received = OSAllocatedUnfairLock(initialState: [String]())
        let capture = MicrophoneCapture(samples: samples, current: {
            RecordingMicrophone(defaultID: "headset", availableIDs: ["headset", "internal"], activeIDs: [],
                                unknownActivity: false, unidentifiedInput: false, builtInID: "internal")
        }, open: { Probe($0, stops: stops, late: late) }) { _, name in
            received.withLock { $0.append(name ?? "duplicate") }
        }
        capture.start()
        for _ in 0..<100 where received.withLock({ $0.count < 2 }) { try? await Task.sleep(for: .milliseconds(40)) }
        await capture.stop()
        late.withLockUnchecked { $0 }?()
        samples.sync {}
        guard received.withLock({ $0 }) == ["headset", "internal"],
              stops.withLock({ $0.count == 2 && Set($0).count == 2 }) else {
            throw CheckFailure("The input watchdog failed to replace the stalled mic exactly once or delivered audio after stop")
        }
    }
}
