import SwiftUI

/// A close-up of the top of a MacBook display. Example readings share the panel's rendering
/// and follow the saved switches without starting sensors or running tools from the preview.
struct SettingsPreview: View {
    let switchedOff: Set<String>

    private static let scale: CGFloat = 0.72
    private static let menuHeight: CGFloat = 23
    private static let displayHeight: CGFloat = 128
    private static let wallpaper = NSImage(named: "PreviewCoast")
    private static let samples: [(part: String, label: String, value: Double, unit: String, fill: Double, decimals: Int)] = [
        ("MEM", "MEM", 63, "%", 0.63, 0),
        ("CPU", "CPU", 27, "%", 0.27, 0),
        ("TEMP", "TEMP", 48, "°C", 0.48, 0),
        ("FAN", "SWAP", 1.3, "GB", 1.3 / 8, 1),
        ("BAT", "BAT", 100, "%", 1, 0)
    ]
    private static let toolNames = ["DICT": "DICTATE", "SCRIBE": "TRANSCRIBE", "CAM": "MIRROR", "TOP": "FREE"]

    var body: some View {
        let glass = UnevenRoundedRectangle(topLeadingRadius: 10, topTrailingRadius: 10)
        let lid = UnevenRoundedRectangle(topLeadingRadius: 18, topTrailingRadius: 18)
        GeometryReader { proxy in
            ZStack(alignment: .top) {
                if let wallpaper = Self.wallpaper {
                    Image(nsImage: wallpaper)
                        .resizable().aspectRatio(contentMode: .fill)
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .clipped().accessibilityHidden(true)
                }
                menuBar
                panel
                    .frame(width: panelWidth).fixedSize(horizontal: true, vertical: true)
                    .scaleEffect(Self.scale, anchor: .top)
                    .frame(width: panelWidth * Self.scale, height: proxy.size.height, alignment: .top)
                lens
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .top)
        }
        .frame(height: Self.displayHeight)
        .background(unlit)
        .clipShape(glass)
        .padding(EdgeInsets(top: 6, leading: 6, bottom: 0, trailing: 6))
        .background(Color(white: 0.025))
        .clipShape(lid)
        .overlay {
            lid.strokeBorder(LinearGradient(colors: [Color(white: 0.42), Color(white: 0.16), Color(white: 0.24)],
                                            startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
                .allowsHitTesting(false)
        }
        .foregroundStyle(.white)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("MacBook notch preview")
    }

    private var menuBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "apple.logo")
            Text("Finder").fontWeight(.semibold)
            Text("File")
            Text("Edit")
            Spacer(minLength: 0)
            Image(systemName: "wifi")
            Image(systemName: "battery.100percent")
            Text("9:41")
        }
        .font(.system(size: 10)).foregroundStyle(.white)
        .padding(.horizontal, 12).frame(height: Self.menuHeight)
        .background(.black.opacity(0.42))
        .accessibilityHidden(true)
    }

    private var lens: some View {
        ZStack {
            Circle().fill(Color(white: 0.065))
            Circle().fill(Color(red: 0.065, green: 0.085, blue: 0.11)).frame(width: 4, height: 4)
            Circle().fill(.white.opacity(0.18)).frame(width: 1.3, height: 1.3).offset(x: -0.6, y: -0.8)
        }
        .frame(width: 6, height: 6).frame(height: Self.menuHeight)
        .allowsHitTesting(false).accessibilityHidden(true)
    }

    private var panel: some View {
        let keys = Parts.tools.filter { !switchedOff.contains($0) } + ["SET"]
        return VStack(spacing: 0) {
            Color.clear.frame(height: Self.menuHeight / Self.scale)
            HStack(spacing: 16) {
                ForEach(Self.samples.indices, id: \.self) { i in
                    let sample = Self.samples[i]
                    if !switchedOff.contains(sample.part) {
                        GaugeView(label: sample.label, value: sample.value, unit: sample.unit, fill: sample.fill,
                                  color: .white, column: i, live: true, decimals: sample.decimals)
                    }
                }
            }
            .padding(EdgeInsets(top: 6, leading: 18, bottom: 14, trailing: 18))
            hairline
            HStack(spacing: 0) {
                ForEach(keys, id: \.self) { name in
                    Cell(name: Self.toolNames[name] ?? name, share: panelWidth / CGFloat(keys.count),
                         last: name == "SET", action: nil) {
                        Glyph(name: name)
                    }
                }
            }
        }
        .background(.black)
        .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 14, bottomTrailingRadius: 14))
    }
}
