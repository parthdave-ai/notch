import Foundation
import Testing
@testable import Logic

// Preset.swift: the arithmetic of a smaller copy: the picture each size keeps, the bits WhatsApp's limit leaves, what
// a copy will weigh, and where it goes. No video is opened or written.

private let k4 = CGSize(width: 3840, height: 2160)

/// `size` fitted into 1920 × 1080, as BALANCED does, as [width, height].
private func fitted(_ size: CGSize) -> [Int] {
    let fit = Preset.fit(size, long: 1920, short: 1080)
    return [fit.width, fit.height]
}

@Test func bestKeepsThePictureAndBalancedFits1080p() {
    let best = Preset.best.plan(size: k4, seconds: 92, sound: true)
    #expect([best.width, best.height] == [3840, 2160] as [Int])
    #expect(best.quality != nil)
    #expect(best.bits == nil)
    #expect(!best.h264)
    let balanced = Preset.balanced.plan(size: k4, seconds: 92, sound: true)
    #expect([balanced.width, balanced.height] == [1920, 1080] as [Int])
    #expect(balanced.quality == 0.45)   // the copy REC's card has always made
}

@Test func fitNeverScalesUpAndKeepsSidesEven() {
    #expect(fitted(CGSize(width: 1280, height: 720)) == [1280, 720])
    #expect(fitted(CGSize(width: 2998, height: 1946)) == [1662, 1080])
    #expect(fitted(CGSize(width: 1001, height: 501)) == [1000, 500])
}

@Test func compactRetryPreservesOrientationAndKeepsSmallScreensAtTheirOriginalSize() throws {
    let portrait = Preset.balanced.plan(size: CGSize(width: 2160, height: 3840), seconds: 2, sound: false)
    let retry = try #require(Preset.balanced.smallerPlan(after: portrait, sourceBytes: 50_000, seconds: 2, audioBits: 0))
    #expect(retry.width == 720 && retry.height == 1280 && retry.rate == 30)
    let small = Preset.balanced.plan(size: CGSize(width: 640, height: 480), seconds: 2, sound: false)
    let smallRetry = try #require(Preset.balanced.smallerPlan(after: small, sourceBytes: 50_000, seconds: 2, audioBits: 0))
    #expect(smallRetry.width == 640 && smallRetry.height == 480)
    #expect(Preset.best.smallerPlan(after: small, sourceBytes: 50_000, seconds: 2, audioBits: 0) == nil)
}

@Test func chatRetryBudgetsForAudioAndKeepsH264() throws {
    let first = Preset.whatsapp.plan(size: k4, seconds: 10, sound: true)
    let retry = try #require(Preset.whatsapp.smallerPlan(after: first, sourceBytes: 500_000, seconds: 10, audioBits: 48_000))
    #expect(retry.bits == 240_000 && retry.h264 && retry.width == 852 && retry.height == 480)
    #expect(Preset.whatsapp.smallerPlan(after: first, sourceBytes: 5_000, seconds: 10, audioBits: 48_000) == nil)
}

@Test func aChatSizePromiseUsesTheCompletedFilesByteCount() throws {
    let source = 96_000_000, seconds = 934.65
    let plan = Preset.whatsapp.plan(size: k4, seconds: seconds, sound: true, audioBits: 64_000)
    #expect(plan.fits)
    #expect(Preset.whatsapp.accepts(bytes: Preset.whatsappLimit, original: source, plan: plan))
    #expect(!Preset.whatsapp.accepts(bytes: Preset.whatsappLimit + 1, original: source, plan: plan))
    #expect(!Preset.whatsapp.accepts(bytes: 1_000, original: 1_000, plan: plan))
    let retry = try #require(Preset.whatsapp.smallerPlan(after: plan, sourceBytes: source, seconds: seconds,
                                                         audioBits: 64_000, encodedBytes: 76_000_000))
    #expect(try #require(retry.bits) < #require(plan.bits))
    let document = Preset.whatsapp.plan(size: k4, seconds: 3600, sound: true)
    #expect(!document.fits && Preset.whatsapp.accepts(bytes: 65_000_000, original: source, plan: document))
    #expect(Preset.balanced.accepts(bytes: 65_000_000, original: source, plan: plan))
}

@Test func aTallVideoIsFittedAsItStands() {
    #expect(fitted(CGSize(width: 2160, height: 3840)) == [1080, 1920])
}

@Test func compressionKeepsRotatedAndMirroredPicturesInTheDisplayFrame() {
    let source = CGSize(width: 3840, height: 2160)
    let plan = Preset.balanced.plan(size: source, seconds: 90, sound: true)
    let output = CGRect(x: 0, y: 0, width: plan.width, height: plan.height)
    let portrait = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: source.height, ty: 0)
    let mirror = CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: source.width, ty: 0)
    #expect(output.applying(plan.displayTransform(from: source, preferred: portrait)) == CGRect(x: 0, y: 0, width: 1080, height: 1920))
    #expect(output.applying(plan.displayTransform(from: source, preferred: mirror)) == output)
    #expect(plan.displayTransform(from: source, preferred: .identity) == .identity)
}

@Test func whatsappIsH264At720pAndThirtyPicturesASecond() {
    let plan = Preset.whatsapp.plan(size: k4, seconds: 92, sound: true)
    #expect(plan.h264)
    #expect([plan.width, plan.height] == [1280, 720] as [Int])
    #expect(plan.rate == 30)
    #expect(plan.bits == Int(1280 * 720 * 4.4))   // a short video gets the bits the picture can use, not all the limit allows
    #expect(plan.fits)
}

@Test(arguments: [240.0, 360, 600, 780])
func whatsappStaysUnderItsLimit(seconds: Double) throws {
    let plan = Preset.whatsapp.plan(size: k4, seconds: seconds, sound: true)
    #expect(plan.fits)
    #expect(try Preset.weight(bits: plan.bits ?? 0, seconds: seconds, sound: true) < Preset.whatsappLimit)
}

@Test func whatsappDropsTo480pWhenTheBitsRunShort() {
    #expect(Preset.whatsapp.plan(size: k4, seconds: 300, sound: true).height == 720)
    #expect(Preset.whatsapp.plan(size: k4, seconds: 600, sound: true).height == 480)
}

@Test func whatsappSaysWhenAVideoIsTooLong() throws {
    let plan = Preset.whatsapp.plan(size: k4, seconds: 3600, sound: true)
    #expect(!plan.fits)
    #expect(plan.bits == 500_000)   // still worth watching, and sent as a document
    #expect(try Preset.weight(bits: plan.bits ?? 0, seconds: 3600, sound: true) > Preset.whatsappLimit)
}

@Test func compressionChoosesAnApplicableAACRate() {
    let stereo = [96_000, 64_000, 80_000, 72_000, 128_000]
    #expect(Preset.audioBits(channels: 2, sourceBits: 60_419.188, supported: stereo) == 64_000)
    #expect(Preset.audioBits(channels: 2, sourceBits: 79_999, supported: stereo) == 72_000)
    #expect(Preset.audioBits(channels: 2, sourceBits: 80_000, supported: stereo) == 80_000)
    #expect(Preset.audioBits(channels: 2, sourceBits: .infinity, supported: stereo) == 96_000)
    #expect(Preset.audioBits(channels: 2, sourceBits: 200_000, supported: stereo) == 96_000)
    #expect(Preset.audioBits(channels: 1, sourceBits: 24_000, supported: [48_000, 32_000]) == 32_000)
    #expect(Preset.audioBits(channels: 1, sourceBits: nil, supported: []) == 48_000)
}

@Test func chatSizeWarningReservesTheAudioBitrateActuallyUsed() throws {
    let audio = Preset.audioBits(channels: 1, sourceBits: 24_000, supported: [32_000, 40_000, 48_000])
    let mono = Preset.whatsapp.plan(size: k4, seconds: 2700, sound: true, audioBits: audio)
    let stereo = Preset.whatsapp.plan(size: k4, seconds: 2700, sound: true, audioBits: Preset.sound)
    #expect(mono.fits && !stereo.fits)
    let bits = try #require(mono.bits)
    #expect(try Preset.weight(bits: bits, seconds: 2700, sound: true, audioBits: audio) < Preset.whatsappLimit)
}

@Test func aSmallPictureGetsNoMoreBitsThanItCanUse() {
    let plan = Preset.whatsapp.plan(size: CGSize(width: 320, height: 240), seconds: 10, sound: false)
    #expect([plan.width, plan.height] == [320, 240] as [Int])
    #expect(plan.bits == Int(320 * 240 * 4.4))
    #expect(plan.fits)
}

@Test func picturesAreNamedByTheirShortSide() {
    #expect(Preset.label(width: 3840, height: 2160) == "4K")
    #expect(Preset.label(width: 1920, height: 1080) == "1080P")
    #expect(Preset.label(width: 1080, height: 1920) == "1080P")   // however the phone was held
    #expect(Preset.label(width: 1280, height: 720) == "720P")
}

@Test func weightAtFixedBits() throws {
    #expect(try Preset.weight(bits: 4_000_000, seconds: 10, sound: false) == 5_000_000)
    #expect(try Preset.weight(bits: 4_000_000, seconds: 10, sound: true) == 5_120_000)
}

@Test func estimateCountsFullPicturesApart() throws {
    // Three trial pieces: a full picture of 200 kB each, then 59 pictures of 5 kB. The whole: 60 s at 60 a second.
    let guess = try Preset.estimate(key: 200_000, others: 3 * 59 * 5_000, frames: 3 * 59, total: 3600, seconds: 60, sound: false)
    // 6 full pictures and 3,594 others, plus 1%. Counting the trial pieces as they stand would say 30 MB.
    #expect(guess == Int(Double(6 * 200_000 + 3594 * 5_000) * 1.01))
}

@Test func estimateAddsTheSound() throws {
    let silent = try Preset.estimate(key: 100_000, others: 100_000, frames: 100, total: 600, seconds: 20, sound: false)
    let heard = try Preset.estimate(key: 100_000, others: 100_000, frames: 100, total: 600, seconds: 20, sound: true)
    #expect(abs(heard - silent - Int(Double(96_000 / 8 * 20) * 1.01)) <= 1)
}

@Test func savedIsAWholePercentAndNeverNegative() {
    #expect(Preset.saved(38, of: 248) == 85)
    #expect(Preset.saved(248, of: 248) == 0)
    #expect(Preset.saved(300, of: 248) == 0)   // a larger copy saved nothing
    #expect(Preset.saved(10, of: 0) == 0)
}

@Test func theCopySitsBesideTheOriginalAndNeverReplacesAFile() {
    let file = URL(fileURLWithPath: "/Videos/Trip.mov")
    #expect(Preset.target(for: file) { _ in false }.path == "/Videos/Trip small.mp4")
    let taken: Set = ["/Videos/Trip small.mp4", "/Videos/Trip small 2.mp4"]
    #expect(Preset.target(for: file) { taken.contains($0.path) }.path == "/Videos/Trip small 3.mp4")
}

@Test func onlyVideosTheMacCanWriteAgainAreCompressed() {
    #expect(Preset.reads(URL(fileURLWithPath: "/a/Clip.MOV")))
    #expect(Preset.reads(URL(fileURLWithPath: "/a/clip.mp4")))
    #expect(!Preset.reads(URL(fileURLWithPath: "/a/clip.mkv")))   // Scribe reads it; the Mac's own encoder does not
    #expect(!Preset.reads(URL(fileURLWithPath: "/a/talk.m4a")))
}

@Test func impossibleMediaEstimatesReturnErrorsWithoutOverflowing() {
    #expect(throws: CocoaError.self) {
        try Preset.weight(bits: 500_000, seconds: Double(Int64.max) / 10, sound: true)
    }
    #expect(throws: CocoaError.self) {
        try Preset.estimate(key: 1_000_000, others: 500_000, frames: 10, total: Int.max / 4, seconds: 1e12, sound: true)
    }
    #expect(Preset.saved(Int.max, of: 1) == 0)
}
