import CoreGraphics
import Testing
@testable import Logic

@Test func recordingBorderAllocatesOnlyEdgesAtEverySize() {
    for rect in [CGRect(x: -3650, y: 199, width: 1920, height: 1080),
                 CGRect(x: 30, y: -500, width: 4, height: 4)] {
        var area: CGFloat = 0
        for edge in RecordingBorder.allCases {
            let frame = edge.frame(around: rect)
            #expect(!frame.contains(CGPoint(x: rect.midX, y: rect.midY)))
            let bounds = CGRect(origin: .zero, size: frame.size)
            for stroke in edge.strokes(in: bounds) { #expect(bounds.contains(stroke)) }
            area += frame.width * frame.height
        }
        let outer = rect.insetBy(dx: -3, dy: -3)
        #expect(area == outer.width * outer.height - rect.width * rect.height)
    }
}
