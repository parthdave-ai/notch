import CoreMedia
import Testing
@testable import Logic

@Test func lateVideoFramesCannotOverwriteTheStartOrResumePicture() {
    func time(_ ticks: Int64) -> CMTime { CMTime(value: ticks, timescale: 60) }
    var frames = RecordingFrameOrder()
    #expect(!frames.hasPicture && frames.canWrite(time(100), removing: .zero))
    frames.didWrite(at: time(100))
    #expect(frames.hasPicture)
    #expect(!frames.canWrite(time(98), removing: .zero))
    #expect(!frames.canWrite(time(100), removing: .zero))
    #expect(frames.canWrite(time(101), removing: .zero))
    let pause = time(35)
    #expect(frames.canWrite(time(144), removing: pause))
    frames.didWrite(at: time(144) - pause)
    #expect(!frames.canWrite(time(142), removing: pause))
    #expect(!frames.canWrite(time(144), removing: pause))
    #expect(frames.canWrite(time(145), removing: pause))
    #expect(!frames.canWrite(.invalid, removing: pause))
}
