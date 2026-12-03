import Testing
@testable import Logic

@Test func laterSelectionAndManualCopyWinOverSlowCapture() {
    var delivery = CaptureDelivery()
    let slowText = delivery.begin(clipboardChange: 4)
    let shot = delivery.begin(clipboardChange: 4)
    #expect(!delivery.isCurrent(slowText))
    #expect(!delivery.canCopy(slowText, clipboardChange: 4))
    #expect(delivery.canCopy(shot, clipboardChange: 4))
    // A separate app or dictation copied something while the current screenshot was encoding.
    #expect(delivery.isCurrent(shot))
    #expect(!delivery.canCopy(shot, clipboardChange: 5))
}
