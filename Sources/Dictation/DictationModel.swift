import AVFoundation

enum DictationModel: Hashable {
    case apple
    case local(RecordingModel)

    init(saved: String?) {
        guard let saved, saved != "apple" else { self = .apple; return }
        let model = RecordingModel(saved: saved)
        self = model.saved == saved ? .local(model) : .apple
    }

    var saved: String {
        switch self {
        case .apple: "apple"
        case .local(let model): model.saved
        }
    }

    func label(scribeName: String?) -> String {
        switch self {
        case .apple: "Apple SpeechTranscriber"
        case .local(let model): model.label(scribeName: scribeName)
        }
    }
}

protocol MicrophoneRecognizer: AnyObject, Sendable {
    func hear(_ buffer: AVAudioPCMBuffer)
    func finish() async throws
    func cancel()
}

/// Converts microphone buffers to owned chunks. The original tap buffer belongs to AVAudioEngine.
final class SpeechBuffers {
    private let format: AVAudioFormat
    private var converter: AVAudioConverter?

    init(format: AVAudioFormat) { self.format = format }

    /// Voice processing can duplicate the same microphone across channels. Preserve each frame of channel zero.
    static func firstChannel(of sound: AVAudioPCMBuffer) -> AVAudioPCMBuffer {
        guard sound.format.channelCount > 1, let from = sound.floatChannelData?[0],
              let format = AVAudioFormat(standardFormatWithSampleRate: sound.format.sampleRate, channels: 1),
              let mono = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: max(sound.frameLength, 1)),
              let to = mono.floatChannelData?[0] else { return sound }
        let frames = Int(sound.frameLength)
        if sound.stride == 1 { to.update(from: from, count: frames) }
        else { for frame in 0..<frames { to[frame] = from[frame * sound.stride] } }
        mono.frameLength = sound.frameLength
        return mono
    }

    func convert(_ sound: AVAudioPCMBuffer?, yield: (AVAudioPCMBuffer) -> Void) throws {
        if let sound, converter?.inputFormat != sound.format {
            if converter != nil { try convert(nil, yield: yield) }
            converter = AVAudioConverter(from: sound.format, to: format)
            guard converter != nil else { throw Scribe.Failure.said("Unsupported microphone format") }
        }
        guard let converter else { return }
        var given = false
        while true {
            guard let piece = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(format.sampleRate / 10)) else {
                throw Scribe.Failure.said("Could not buffer microphone audio")
            }
            var error: NSError?
            let status = converter.convert(to: piece, error: &error) { _, next in
                if let sound, !given { given = true; next.pointee = .haveData; return sound }
                next.pointee = sound == nil ? .endOfStream : .noDataNow
                return nil
            }
            if status == .error { throw error ?? CocoaError(.fileReadUnknown) }
            if piece.frameLength > 0 { yield(piece) }
            if status != .haveData || piece.frameLength == 0 { return }
        }
    }
}
