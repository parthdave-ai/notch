import SwiftUI

/// A saved switch can be on while its event tap waits for permission.
enum FeatureReadiness: Equatable {
    case pending, active, blocked(String)

    init(error: String?) {
        self = error.map(Self.blocked) ?? .active
    }

    var issue: String? {
        if case let .blocked(reason) = self { return reason }
        return nil
    }
}

struct HyperKeyGuide: View {
    let enabled: Bool
    let readiness: FeatureReadiness

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if enabled, let issue = readiness.issue { caption(Text(issue)) }

            VStack(alignment: .leading, spacing: 9) {
                heading("HOLD CAPS LOCK")
                HStack(spacing: 6) {
                    keycap("⌃", "Control")
                    keycap("⌥", "Option")
                    keycap("⇧", "Shift")
                    keycap("⌘", "Command")
                }
                Text("Hold Caps Lock and press D to send all four modifiers with D.")
            }
            hairline
            VStack(alignment: .leading, spacing: 4) {
                heading("TAP CAPS LOCK")
                Text("A tap on its own does nothing while Hyper Key is active. Switch it off to restore your usual Caps Lock behavior.")
            }
            VStack(alignment: .leading, spacing: 4) {
                heading("ASSIGN A SHORTCUT")
                Text("With Hyper Key on, choose a tool in Shortcuts and press Caps Lock with the key you want.")
            }
        }
        .font(.system(size: 13)).foregroundStyle(Color(white: 0.83))
        .lineLimit(nil).fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 8).padding(.bottom, 6)
    }

    private func keycap(_ symbol: String, _ name: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(symbol).font(.system(size: 20, weight: .medium)).foregroundStyle(.white)
            Text(name).font(mono(10)).foregroundStyle(Color(white: 0.70))
        }
        .padding(.leading, 9).frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
        .background(LinearGradient(colors: [Color(white: 0.15), Color(white: 0.085)],
                                   startPoint: .top, endPoint: .bottom), in: RoundedRectangle(cornerRadius: 7))
        .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(.white.opacity(0.17)) }
        .accessibilityElement(children: .ignore).accessibilityLabel(name)
    }
}
