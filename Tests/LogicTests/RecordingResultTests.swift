import Foundation
import Testing
@testable import Logic

@MainActor @Suite struct RecordingResultTests {
    private let output = URL(fileURLWithPath: "/temporary/Rec small.mp4")

    @Test func menuAndFileFeedbackHaveFiniteLifetimes() {
        let result = RecordingResult()
        #expect(result.dismissAfter == 6)
        result.more = true
        #expect(result.dismissAfter == 12)
        result.saving = true
        #expect(result.dismissAfter == nil)
        result.feedback("File copied", paste: true)
        result.saving = false
        #expect(!result.more && result.pasteHint)
        #expect(result.dismissAfter == 6 && result.countdownID == 1)
    }

    @Test func smallerCopyRestartsTheTimerAndCanBeCopied() async {
        let result = RecordingResult()
        result.compress({ progress in
            progress(0.5)
            return (output, 1250)
        }, failed: { _ in Issue.record("Unexpected failure") })
        #expect(result.busy && result.dismissAfter == nil)
        await result.job?.value
        #expect(result.compressed?.file == output && result.compressed?.bytes == 1250)
        #expect(result.fraction == 0.5 && result.notice == "Smaller copy ready")
        #expect(!result.busy && result.dismissAfter == 6 && result.countdownID == 1)
    }

    @Test func noSavingsAndFailedExportsReturnToTheOriginalAndRestartTheTimer() async {
        let result = RecordingResult()
        result.compress({ _ in nil }, failed: { _ in Issue.record("Unexpected failure") })
        await result.job?.value
        #expect(result.compressed == nil && result.notice == "No smaller copy made")
        #expect(result.dismissAfter == 6 && result.countdownID == 1)
        var failures = 0
        result.compress({ _ in throw CocoaError(.fileWriteOutOfSpace) }, failed: { _ in failures += 1 })
        await result.job?.value
        #expect(failures == 1 && result.compressed == nil && result.notice == "Compression failed")
        #expect(result.dismissAfter == 6 && result.countdownID == 2)
    }

    @Test func canceledWorkerCannotClearAnImmediateRetryOrStrandTheNotification() async {
        let result = RecordingResult()
        // Keep an old encoder alive past cancellation, as a native writer can be while flushing.
        let (barrier, release) = AsyncStream.makeStream(of: Bool.self)
        result.compress({ progress in
            await Task.detached { for await _ in barrier { break } }.value
            progress(0.97)
            throw CocoaError(.fileWriteUnknown)
        }, failed: { _ in Issue.record("The canceled operation leaked a failure") })
        let oldTask = result.job
        result.cancelCompression()
        #expect(!result.busy && result.notice == "Compression canceled" && result.dismissAfter == 6)
        let (retryBarrier, releaseRetry) = AsyncStream.makeStream(of: Bool.self)
        result.compress({ _ in
            for await _ in retryBarrier { break }
            return (output, 1250)
        }, failed: { _ in Issue.record("Retry failed") })
        release.yield(true)
        release.finish()
        await oldTask?.value
        #expect(result.busy && result.fraction == 0 && result.notice == nil)
        releaseRetry.yield(true)
        releaseRetry.finish()
        await result.job?.value
        #expect(result.compressed?.file == output)
        #expect(result.dismissAfter == 6 && result.countdownID == 2)
    }
}
