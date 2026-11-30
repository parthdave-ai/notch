import SwiftUI

/// A pinned top-down view of a US ANSI MacBook deck. It reflects Hyper Key readiness without listening to keystrokes.
struct KeyboardPreview: View {
    let enabled: Bool
    let readiness: FeatureReadiness

    private var active: Bool { enabled && readiness == .active }
    private var waiting: Bool { enabled && !active }

    var body: some View {
        Canvas { context, size in
            var pen = context
            let scale = min(size.width / 618, size.height / 166)
            pen.translateBy(x: (size.width - 618 * scale) / 2, y: (size.height - 166 * scale) / 2)
            pen.scaleBy(x: scale, y: scale)
            drawDeck(in: pen)
        }
        .frame(height: 166)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("MacBook keyboard preview")
        .accessibilityValue(active ? "Hyper Key active. Caps Lock, Control, Option, Shift and Command are lit." :
                            waiting ? "Hyper Key is waiting." : "Hyper Key off.")
        .allowsHitTesting(false)
    }

    private enum Kind { case plain, caps, modifier, touchID, halfArrow, stackedArrows }
    private struct Key {
        let label: String
        var units: CGFloat
        var kind: Kind
        var symbol: String?
        init(_ label: String, _ units: CGFloat = 1, _ kind: Kind = .plain, symbol: String? = nil) {
            self.label = label
            self.units = units
            self.kind = kind
            self.symbol = symbol
        }
    }

    private static let rows: [[Key]] = {
        func letters(_ text: String) -> [Key] { text.map { Key(String($0)) } }
        let functions = ["sun.min", "sun.max", "rectangle.3.group", "magnifyingglass", "mic", "moon",
                         "backward.fill", "playpause.fill", "forward.fill", "speaker.slash.fill", "speaker.wave.1.fill", "speaker.wave.3.fill"]
        return [
            [Key("esc", 1.5)] + functions.enumerated().map { Key("F\($0.offset + 1)", symbol: $0.element) } + [Key("", 1.5, .touchID)],
            letters("`1234567890-=") + [Key("delete", 2)],
            [Key("tab", 1.5)] + letters("QWERTYUIOP[]") + [Key("\\", 1.5)],
            [Key("caps lock", 1.75, .caps)] + letters("ASDFGHJKL;'") + [Key("return", 2.25)],
            [Key("shift", 2.25, .modifier, symbol: "shift")] + letters("ZXCVBNM,./") + [Key("shift", 2.75)],
            [Key("fn", symbol: "globe"), Key("control", 1, .modifier, symbol: "control"),
             Key("option", 1, .modifier, symbol: "option"), Key("command", 1.25, .modifier, symbol: "command"),
             Key("", 5.5), Key("command", 1.25, symbol: "command"), Key("option", symbol: "option"),
             Key("◀", 1, .halfArrow), Key("", 1, .stackedArrows), Key("▶", 1, .halfArrow)]
        ]
    }()

    private static let grille: Path = {
        Path { path in
            for startX in [29.0, 549.0] {
                for row in 0..<38 {
                    for column in 0..<12 {
                        let x = startX + Double(column) * 3.4 + (row.isMultiple(of: 2) ? 0 : 1.7)
                        path.addEllipse(in: CGRect(x: x, y: 21 + Double(row) * 3.4, width: 1.15, height: 1.15))
                    }
                }
            }
        }
    }()

    private func drawDeck(in pen: GraphicsContext) {
        let deck = Path(roundedRect: CGRect(x: 0.6, y: 0.6, width: 616.8, height: 164.8), cornerRadius: 12)
        pen.fill(deck, with: .linearGradient(Gradient(colors: [Color(white: 0.21), Color(white: 0.31), Color(white: 0.20)]),
                                            startPoint: .zero, endPoint: CGPoint(x: 510, y: 220)))
        pen.stroke(deck, with: .color(.white.opacity(0.31)), lineWidth: 1)
        pen.fill(Path(roundedRect: CGRect(x: 93, y: 1, width: 432, height: 4), cornerRadius: 2), with: .color(.black.opacity(0.87)))
        pen.fill(Self.grille, with: .color(.black.opacity(0.74)))

        let unit: CGFloat = 29.8, rowHeight: CGFloat = 23.7
        let startX = (618 - 15 * unit) / 2, startY: CGFloat = 13
        let well = Path(roundedRect: CGRect(x: startX - 3, y: startY - 3, width: 15 * unit + 6, height: 6 * rowHeight + 6), cornerRadius: 7)
        pen.fill(well, with: .color(Color(white: 0.038)))
        pen.stroke(well, with: .color(.white.opacity(0.19)), lineWidth: 0.75)
        for (row, keys) in Self.rows.enumerated() {
            var x = startX
            for key in keys {
                let cell = CGRect(x: x, y: startY + CGFloat(row) * rowHeight, width: key.units * unit, height: rowHeight)
                if key.kind == .stackedArrows {
                    draw(Key("▲"), in: cell.divided(atDistance: rowHeight / 2, from: .minYEdge).slice, with: pen)
                    draw(Key("▼"), in: cell.divided(atDistance: rowHeight / 2, from: .minYEdge).remainder, with: pen)
                } else if key.kind == .halfArrow {
                    draw(key, in: cell.divided(atDistance: rowHeight / 2, from: .maxYEdge).slice, with: pen)
                } else {
                    draw(key, in: cell, with: pen)
                }
                x += cell.width
            }
        }
    }

    private func draw(_ key: Key, in cell: CGRect, with pen: GraphicsContext) {
        let frame = cell.insetBy(dx: 1.45, dy: 1.4)
        let face = Path(roundedRect: frame, cornerRadius: min(3.1, frame.height / 4))
        let lit = active && (key.kind == .caps || key.kind == .modifier)
        let top = Color(white: lit ? 0.31 : 0.145), bottom = Color(white: lit ? 0.16 : 0.075)
        pen.fill(face, with: .linearGradient(Gradient(colors: [top, bottom]),
                                            startPoint: CGPoint(x: frame.midX, y: frame.minY), endPoint: CGPoint(x: frame.midX, y: frame.maxY)))
        pen.stroke(face, with: .color(.white.opacity(lit ? 0.63 : 0.16)), lineWidth: 0.7)
        let lettering = Color(white: lit ? 1 : 0.82)
        if key.kind == .touchID {
            pen.stroke(Path(ellipseIn: CGRect(x: frame.midX - 6, y: frame.midY - 6, width: 12, height: 12)),
                       with: .color(.white.opacity(0.27)), lineWidth: 0.9)
        } else if key.kind == .caps {
            let point = CGPoint(x: frame.minX + 7, y: frame.minY + 6)
            let light: Color = waiting ? amber : active ? .white : Color(white: 0.29)
            if enabled {
                let glow = Path(ellipseIn: CGRect(x: point.x - 6, y: point.y - 6, width: 12, height: 12))
                pen.fill(glow, with: .radialGradient(Gradient(colors: [light.opacity(0.78), .clear]), center: point, startRadius: 0, endRadius: 6))
            }
            pen.fill(Path(ellipseIn: CGRect(x: point.x - 1.75, y: point.y - 1.75, width: 3.5, height: 3.5)), with: .color(light))
            pen.draw(Text(key.label).font(.system(size: 7)).foregroundColor(lettering),
                     at: CGPoint(x: frame.minX + 5, y: frame.maxY - 2.2), anchor: .bottomLeading)
        } else if let symbol = key.symbol {
            var icon = pen.resolve(Image(systemName: symbol))
            icon.shading = .color(lettering)
            let scale = min(11 / max(1, icon.size.width), 7.5 / max(1, icon.size.height))
            let size = CGSize(width: icon.size.width * scale, height: icon.size.height * scale)
            pen.draw(icon, in: CGRect(x: frame.midX - size.width / 2, y: frame.minY + 2.5, width: size.width, height: size.height))
            pen.draw(Text(key.label).font(.system(size: 6.2)).foregroundColor(lettering),
                     at: CGPoint(x: frame.midX, y: frame.maxY - 2), anchor: .bottom)
        } else if !key.label.isEmpty {
            let small = key.label.count > 1 || cell.height < 15
            pen.draw(Text(key.label).font(.system(size: small ? 7.2 : 9.5)).foregroundColor(lettering),
                     at: CGPoint(x: frame.midX, y: frame.midY))
        }
    }
}
