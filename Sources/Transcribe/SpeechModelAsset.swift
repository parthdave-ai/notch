import Foundation

/// Published weights compatible with the bundled decoders. Sizes and SHA-256 come from the model revisions.
enum SpeechModelAsset: String, CaseIterable {
    case whisper, parakeet
    var title: String { self == .whisper ? "Whisper Base" : "Parakeet TDT v3" }
    var filename: String { self == .whisper ? "ggml-base.bin" : "ggml-parakeet-tdt-0.6b-v3-q8_0.bin" }
    var bytes: Int64 { self == .whisper ? 147_951_465 : 668_757_119 }
    var digest: String {
        self == .whisper ? "60ed5bc3dd14eea856493d334349b405782ddcaf0028d4b5df4088345fba2efe" : "4d64e9e96c2792186d072fde0034df0ad670cf680a2f53069052ead827fd600e"
    }
    static var directory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appending(path: "Notch/Speech Models")
    }
}
