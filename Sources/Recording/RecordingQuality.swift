import AVFoundation
import ScreenCaptureKit

enum RecordingQuality: String, CaseIterable {
    case small = "SMALL"
    case balanced = "BALANCED"
    case sharp = "SHARP"

    init(saved: String?) { self = saved.flatMap(Self.init(rawValue:)) ?? .balanced }

    var resolutionLabel: String {
        switch self {
        case .small: return "UP TO 1280 × 720"
        case .balanced: return "UP TO 1920 × 1080"
        case .sharp: return "NATIVE RESOLUTION"
        }
    }

    /// ScreenCaptureKit scales the whole selected rectangle to the encoder's destination.
    /// Leave its point-based sourceRect intact, including on portrait and external displays.
    func sizeOutput(_ config: SCStreamConfiguration) {
        let native = CGSize(width: config.width, height: config.height)
        let pixels: (width: Int, height: Int)
        switch self {
        case .small: pixels = Preset.fit(native, long: 1280, short: 720)
        case .balanced: pixels = Preset.fit(native, long: 1920, short: 1080)
        case .sharp: pixels = Preset.fit(native, long: .infinity, short: .infinity)
        }
        config.width = pixels.width
        config.height = pixels.height
    }

    var encoding: (picture: Double, codec: AudioFormatID, sound: Int, voice: Int) {
        switch self {
        case .small: return (0.55, kAudioFormatMPEG4AAC_HE, 64_000, 48_000)
        case .balanced: return (0.7, kAudioFormatMPEG4AAC, 128_000, 64_000)
        case .sharp: return (0.85, kAudioFormatMPEG4AAC, 192_000, 96_000)
        }
    }
}
