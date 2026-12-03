import Foundation

/// The three sizes a video dropped on the notch can be made, and the arithmetic behind each: the picture it keeps, how
/// hard that is pressed, and what the copy will weigh. Nothing here opens a file; `Compress` does the work.
enum Preset: String, CaseIterable {
    case best       // the picture's own size, pressed only as far as the eye cannot tell
    case balanced   // fits 1920 × 1080: the copy REC's card makes
    case whatsapp   // small enough for WhatsApp to send as a video, in the kind of file every phone plays

    /// What a preset does to one video.
    struct Plan: Equatable {
        var width: Int, height: Int   // the picture as it is stored, before any turn
        var h264 = false              // H.264, which every phone and chat app plays; otherwise HEVC, about half the bits for the same picture
        var quality: Float?           // how good the picture is, 0 to 1, whatever that costs in bits
        var bits: Int?                // or a fixed number of bits a second for the picture
        var rate: Double?             // at most this many pictures a second; nil keeps them all
        var fits = true               // false when the video is too long to come in under WhatsApp's limit

        /// Phone videos often rotate or mirror the stored pixels, then translate the result back into view.
        /// That translation is in pixels of the old image and must follow the resized display bounds.
        func displayTransform(from source: CGSize, preferred: CGAffineTransform) -> CGAffineTransform {
            let old = CGRect(origin: .zero, size: source).applying(preferred)
            let resized = CGRect(x: 0, y: 0, width: width, height: height).applying(preferred)
            guard old.width > 0, old.height > 0 else { return preferred }
            var transform = preferred
            transform.tx += old.minX * resized.width / old.width - resized.minX
            transform.ty += old.minY * resized.height / old.height - resized.minY
            return transform
        }
    }

    /// Bits a second for the one sound track: plain AAC (see `Compress`).
    static let sound = 96_000

    /// The source reports its measured average. AAC accepts specific target rates for the
    /// output sample rate and channel count. Use the closest supported rate within the budget,
    /// or the encoder's minimum when the source is quieter than that.
    static func audioBits(channels: Int, sourceBits: Double?, supported: [Int]) -> Int {
        let ceiling = channels == 1 ? 48_000 : sound
        let floor = channels == 1 ? 24_000 : 48_000
        let target = sourceBits.flatMap { $0.isFinite && $0 > 0 ? min(Double(ceiling), max(Double(floor), $0)) : nil }
            ?? Double(ceiling)
        let available = supported.filter { $0 > 0 }
        return available.filter { Double($0) <= target }.max() ?? available.min() ?? ceiling
    }

    /// The largest video WhatsApp sends as a video on a slow connection, in bytes, by its own help pages (November
    /// 2026); on a fast one it takes 100 MB. Anything larger has to go as a document.
    static let whatsappLimit = 64_000_000
    /// How much of that limit a copy aims for: the encoder lands near the bits it is given, not on them.
    private static let aim = 0.94
    // The sharing encoder already permits this budget on its compact 480p retry.
    private static let minimumChatVideoBits = 100_000
    /// The encoder starts a fresh full picture at least this often, in pictures.
    static let keyEvery = 600

    /// The key's name in the panel.
    var name: String { rawValue.uppercased() }

    /// What this preset makes of a video whose picture is `size` (as stored) and which runs for `seconds`.
    func plan(size: CGSize, seconds: Double, sound: Bool, audioBits: Int = Preset.sound) -> Plan {
        switch self {
        case .best:
            // Measured on 30 seconds of a 720p recording of a video call, each copy scored against the original
            // (SSIM, 1 is identical): 0.45 scored 0.965 at 1.6 MB, 0.62 scored 0.983 at 3.0 MB, and 0.75 scored
            // 0.989 at 5.9 MB: twice the file for a difference no one could point at.
            let (width, height) = Preset.fit(size, long: .infinity, short: .infinity)
            return Plan(width: width, height: height, quality: 0.62)
        case .balanced:
            // 0.45 was chosen by measuring on a 31-minute 3K recording of a video call: 78% smaller, and a face
            // against a plain wall still looked clean; 0.35 saved 6% more and showed blocks.
            let (width, height) = Preset.fit(size, long: 1920, short: 1080)
            return Plan(width: width, height: height, quality: 0.45)
        case .whatsapp:
            // The bits the limit leaves for the picture. With enough of them it stays 720p, WhatsApp's own size for
            // a video; a long video gets 480p, where the same bits go further.
            let budget = Int(Double(Preset.whatsappLimit) * Preset.aim * 8 / max(seconds, 1)) - (sound ? audioBits : 0)
            let sharp = budget >= 1_200_000
            let (width, height) = sharp ? Preset.fit(size, long: 1280, short: 720) : Preset.fit(size, long: 854, short: 480)
            // Use the available chat budget down to the same 480p floor as the retry. When even
            // that cannot fit, the chooser offers a document with a more readable picture.
            let most = Int(Double(width * height) * 4.4)
            let fits = budget >= min(most, Self.minimumChatVideoBits)
            let bits = min(most, fits ? budget : 500_000)
            return Plan(width: width, height: height, h264: true, bits: bits, rate: 30, fits: fits)
        }
    }

    /// A chat-sized export has to satisfy both the promised limit and the original-file check.
    /// A preset explicitly labeled over the limit is offered for sending as a document.
    func accepts(bytes: Int, original: Int, plan: Plan) -> Bool {
        bytes > 0 && bytes < original && (self != .whatsapp || !plan.fits || bytes <= Self.whatsappLimit)
    }

    /// One additional sharing encode when the first copy actually weighs at least as much as the input.
    func smallerPlan(after first: Plan, sourceBytes: Int, seconds: Double, audioBits: Int, encodedBytes: Int? = nil) -> Plan? {
        guard seconds.isFinite, seconds > 0, sourceBytes > 0 else { return nil }
        let size = CGSize(width: first.width, height: first.height)
        let limit = self == .whatsapp && first.fits ? min(sourceBytes, Self.whatsappLimit) : sourceBytes
        let available = Double(limit) * 8 / seconds * 0.72 - Double(audioBits)
        switch self {
        case .best:
            return nil
        case .balanced:
            let fitted = Self.fit(size, long: 1280, short: 720)
            // For moving footage, spend a fraction of its actual input bitrate. Sparse desktop captures
            // can fall below even a small fixed bitrate, so keep their second pass in quality mode.
            if available >= 160_000 {
                return Plan(width: fitted.width, height: fitted.height, bits: Int(min(available, 1_600_000)), rate: 30)
            }
            return Plan(width: fitted.width, height: fitted.height, quality: 0.36, rate: 30)
        case .whatsapp:
            guard let initialBits = first.bits else { return nil }
            // Below this budget, a second H.264 pass would sacrifice legibility for a tiny file.
            var bits = available
            if let encodedBytes, encodedBytes > 0 {
                let measured = Double(encodedBytes) * 8 / seconds - Double(audioBits)
                if measured > 0 { bits = min(bits, Double(initialBits) * available / measured) }
            }
            guard bits >= Double(Self.minimumChatVideoBits), bits < Double(initialBits) else { return nil }
            let fitted = Self.fit(size, long: 854, short: 480)
            return Plan(width: fitted.width, height: fitted.height, h264: true, bits: Int(bits), rate: 30, fits: first.fits)
        }
    }

    /// `size` scaled down, never up, until its long side is at most `long` and its short side at most `short`, with
    /// even sides, as the encoder wants. A tall video is fitted as it stands, not as if it lay on its side.
    static func fit(_ size: CGSize, long: CGFloat, short: CGFloat) -> (width: Int, height: Int) {
        let longer = max(size.width, size.height, 2), shorter = max(min(size.width, size.height), 2)
        let scale = min(1, long / longer, short / shorter)
        return (max(2, Int(size.width * scale) & ~1), max(2, Int(size.height * scale) & ~1))
    }

    /// A picture's size the way people say it, by its short side: "4K", "1080P", "720P".
    static func label(width: Int, height: Int) -> String {
        let short = min(width, height)
        return short >= 2160 ? "4K" : "\(short)P"
    }

    /// What a copy written at a fixed number of bits a second will weigh, in bytes.
    static func weight(bits: Int, seconds: Double, sound: Bool, audioBits: Int = Preset.sound) throws -> Int {
        try byteCount((Double(bits) + (sound ? Double(audioBits) : 0)) / 8 * seconds)
    }

    /// What the whole copy will weigh, in bytes, guessed from short pieces of it compressed as a test. Each piece
    /// begins with a full picture, far heavier than the ones after it, and the real copy has one only every
    /// `keyEvery` pictures: so the two kinds are counted apart. `key` is the weight of one full picture, `others` the
    /// weight of the `frames` pictures that followed, `total` how many pictures the whole copy will have.
    static func estimate(key: Int, others: Int, frames: Int, total: Int, seconds: Double, sound: Bool, audioBits: Int = Preset.sound) throws -> Int {
        let keys = max(1, (Double(total) / Double(Preset.keyEvery)).rounded(.up))
        let picture = keys * Double(key) + max(Double(total) - keys, 0) * Double(others) / Double(max(frames, 1))
        return try byteCount((picture + (sound ? Double(audioBits) / 8 * seconds : 0)) * 1.01)
    }

    private static func byteCount(_ value: Double) throws -> Int {
        guard value >= 0, let count = Int(exactly: value.rounded(.down)) else { throw CocoaError(.fileReadCorruptFile) }
        return count
    }

    /// How much smaller `now` is than `was`, in whole percent: 85 for a copy that is 15% of the original. Never
    /// below 0: a copy that came out larger saved nothing.
    static func saved(_ now: Int, of was: Int) -> Int {
        guard was > 0, now >= 0, now < was else { return 0 }
        return Int(((1 - Double(now) / Double(was)) * 100).rounded())
    }

    /// Where the smaller copy of `file` goes: next to it, under the same name with "small" added, as REC's card
    /// names its copy. A name already `taken` is left alone: the copy is numbered instead.
    static func target(for file: URL, taken: (URL) -> Bool = { _ in false }) -> URL {
        let folder = file.deletingLastPathComponent(), name = file.deletingPathExtension().lastPathComponent
        var target = folder.appendingPathComponent(name + " small.mp4"), number = 2
        while taken(target) {
            target = folder.appendingPathComponent("\(name) small \(number).mp4")
            number += 1
        }
        return target
    }

    /// Whether `file` is a video the Mac itself can open and write again, going by the ending of its name. Others
    /// (mkv, webm, avi) can be transcribed, by Scribe, but not compressed.
    static func reads(_ file: URL) -> Bool { ["mov", "mp4", "m4v"].contains(file.pathExtension.lowercased()) }
}
