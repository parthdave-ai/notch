import CoreGraphics

/// Four narrow window frames in screen coordinates. No recording border allocates a
/// transparent backing surface over the middle of the recorded desktop.
enum RecordingBorder: CaseIterable {
    case bottom, top, left, right

    func frame(around region: CGRect) -> CGRect {
        switch self {
        case .bottom, .top:
            return CGRect(x: region.minX - 3, y: self == .bottom ? region.minY - 3 : region.maxY,
                          width: region.width + 6, height: 3)
        case .left, .right:
            return CGRect(x: self == .left ? region.minX - 3 : region.maxX, y: region.minY,
                          width: 3, height: region.height)
        }
    }

    /// One pixel-wide line next to the region and short, wider brackets at both ends, in points.
    func strokes(in bounds: CGRect) -> [CGRect] {
        switch self {
        case .bottom, .top:
            let cap = min(12, bounds.width)
            return [CGRect(x: 0, y: self == .bottom ? 2 : 0, width: bounds.width, height: 1),
                    CGRect(x: 0, y: 0, width: cap, height: 3),
                    CGRect(x: bounds.width - cap, y: 0, width: cap, height: 3)]
        case .left, .right:
            let cap = min(9, bounds.height)
            return [CGRect(x: self == .left ? 2 : 0, y: 0, width: 1, height: bounds.height),
                    CGRect(x: 0, y: 0, width: 3, height: cap),
                    CGRect(x: 0, y: bounds.height - cap, width: 3, height: cap)]
        }
    }
}
