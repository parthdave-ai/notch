import SwiftUI

/// A fixed cell reveals the action name on hover or keyboard focus.
struct RecordingAction: View {
    let name: String
    let icon: String
    let action: () -> Void
    @State private var hover = false
    @FocusState private var focused: Bool

    var body: some View {
        Button(action: action) {
            ZStack {
                Image(systemName: icon).font(.system(size: 15)).opacity(hover || focused ? 0 : 1)
                Text(name).font(mono(10)).opacity(hover || focused ? 1 : 0)
            }
            .frame(maxWidth: .infinity).frame(height: 33)
            .background(hover || focused ? unlit : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).focused($focused)
        .onHover { hover = $0 }
        .accessibilityLabel(name)
        .help(name)
    }
}
