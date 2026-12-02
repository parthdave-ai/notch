import AppKit

enum SnapAppearance {
    static let settleDuration = 0.18
    static let radius: CGFloat = 6
    static let lineWidth: CGFloat = 1.5
    static let dash: [CGFloat] = [5, 3]
    static let fillOpacity = 0.08
}

/// Frame of each dashed edge in AppKit screen coordinates. The rounded corners fit in the
/// horizontal strips. The middle of a snapped player never has a Notch window over it.
enum SnapEdge: CaseIterable {
    case top, bottom, left, right

    func frame(in outline: CGRect) -> CGRect {
        let depth = min(ceil(SnapAppearance.radius + (SnapAppearance.lineWidth + 1.5) / 2), outline.height / 2)
        let width = min(ceil(SnapAppearance.lineWidth + 1.5), outline.width / 2)
        switch self {
        case .top, .bottom:
            return CGRect(x: outline.minX, y: self == .top ? outline.maxY - depth : outline.minY,
                          width: outline.width, height: depth)
        case .left, .right:
            return CGRect(x: self == .right ? outline.maxX - width : outline.minX, y: outline.minY + depth,
                          width: width, height: max(0, outline.height - 2 * depth))
        }
    }
}

/// Where a swipe can send a window. Each place is a rectangle inside a screen one unit wide and one
/// unit tall, measured from the top left; minimising has no rectangle of its own, only a picture.
/// Two more are not places at all: `full` is the Mac's own full screen, and `close` closes the window.
enum Place: CaseIterable {
    case left, right, fill, minimize, topLeft, topRight, lowLeft, lowRight, full, close

    /// A desktop placement can use the first readable frame after a native exit. The later readback
    /// corrects it if the window manager restores the previous size during the Space transition.
    func canPlaceOnDesktop(windowFull: Bool?, spaceFull: Bool, frame: CGRect) -> Bool {
        switch self {
        case .left, .right, .fill, .topLeft, .topRight, .lowLeft, .lowRight:
            return windowFull == false && !spaceFull && !frame.isEmpty
        case .minimize, .full, .close:
            return false
        }
    }

    /// The part of the screen the window takes, and the part of the small picture that lights up.
    var unit: CGRect {
        switch self {
        case .left: CGRect(x: 0, y: 0, width: 0.5, height: 1)
        case .right: CGRect(x: 0.5, y: 0, width: 0.5, height: 1)
        case .fill, .full, .close: CGRect(x: 0, y: 0, width: 1, height: 1)
        case .minimize: CGRect(x: 5.0 / 23, y: 10.0 / 14, width: 13.0 / 23, height: 4.0 / 14)   // a bar at the bottom edge: the Dock
        case .topLeft: CGRect(x: 0, y: 0, width: 0.5, height: 0.5)
        case .topRight: CGRect(x: 0.5, y: 0, width: 0.5, height: 0.5)
        case .lowLeft: CGRect(x: 0, y: 0.5, width: 0.5, height: 0.5)
        case .lowRight: CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5)
        }
    }

    /// Round the shared edges once in screen coordinates, including on displays with negative origins.
    func frame(in room: CGRect) -> CGRect {
        let unit = self.unit
        func x(_ part: CGFloat) -> CGFloat { (room.minX + part * room.width).rounded() }
        func y(_ part: CGFloat) -> CGFloat { (room.minY + part * room.height).rounded() }
        return CGRect(x: x(unit.minX), y: y(unit.minY), width: x(unit.maxX) - x(unit.minX), height: y(unit.maxY) - y(unit.minY))
    }

    /// What the picture lights up in. Everything that only moves the window is white. The three things the
    /// window's own buttons do take those buttons' colours: green for full screen, yellow to minimise, red to close.
    var color: NSColor {
        switch self {
        case .full: .systemGreen
        case .minimize: .systemYellow
        case .close: .systemRed
        default: .white
        }
    }

    /// Full screen and closing take over the whole picture, edge included, so they cannot be mistaken for filling the screen.
    var whole: Bool { self == .full || self == .close }
}
