import Foundation

/// The two sources have separate heartbeats. An empty mic must remain visible even during loud playback.
struct RecordingLevels {
    struct Source {
        var peak: Float = 0
        var lastBuffer: ContinuousClock.Instant?
        var lastSignal: ContinuousClock.Instant?

        mutating func observe(_ value: Float, at now: ContinuousClock.Instant) {
            peak = max(peak, min(value, 1))
            lastBuffer = now
            if value > 0.000001 { lastSignal = now }
        }

        mutating func read(since start: ContinuousClock.Instant, at now: ContinuousClock.Instant, mic: Bool) -> Reading {
            defer { peak = 0 }
            let missing = (lastBuffer ?? start).duration(to: now) > (mic ? .seconds(1) : .seconds(3))
            // Digital silence can be an intentional hardware mute. Flag it without overriding it.
            let silent = mic && (lastSignal ?? start).duration(to: now) > .seconds(5)
            return Reading(peak: peak, state: missing ? .missing : silent ? .silent : .live)
        }
    }

    struct Reading {
        enum State { case live, missing, silent }
        let peak: Float
        let state: State

        func level(after previous: Double) -> Double {
            guard state == .live else { return 0 }
            return max(0, previous - 0.04, 1 + log10(Double(peak)) * 20 / 48)
        }
    }

    var microphone = Source()
    var computer = Source()
    var inputName = ""
    let start = ContinuousClock.now
    private var lastRetry: ContinuousClock.Instant?

    init(inputName: String = "") { self.inputName = inputName }

    mutating func retryComputerAudio(at now: ContinuousClock.Instant = .now) -> Bool {
        guard (computer.lastBuffer ?? start).duration(to: now) > .seconds(3),
              lastRetry.map({ $0.duration(to: now) >= .seconds(5) }) ?? true else { return false }
        lastRetry = now
        return true
    }

    mutating func read(at now: ContinuousClock.Instant = .now) -> (mic: Reading, mac: Reading, name: String) {
        (microphone.read(since: start, at: now, mic: true), computer.read(since: start, at: now, mic: false), inputName)
    }
}
