import SwiftUI

/// A text key that fires on mouse-down. One rule for every surface:
/// an action key (`on` is nil) fills white under the pointer;
/// a switch is white when on and hollow grey when off, and only ever fills white when it is on (and `lit`),
/// so the pointer gives it an outline instead and a white block always means ON.
struct Key<Label: View>: View {
    var on: Bool? = nil   // nil: an action key. true or false: a switch
    var lit = false       // a switch that fills white while on, like the recording options
    let action: () -> Void
    @ViewBuilder let label: Label
    @State private var hot = false

    var body: some View {
        let filled = on.map { $0 && lit } ?? hot
        label
            .foregroundStyle(filled ? .black : on == false && !hot ? gray : .white)
            .background(filled ? .white : .clear)
            .overlay { if on != nil, hot { Outline(color: filled ? .black : .white).padding(filled ? 2 : 0) } }
            .contentShape(Rectangle())
            .key($hot, action: action)
            .accessibilityValue(on.map { $0 ? "On" : "Off" } ?? "")
    }
}

extension View {
    /// What every key does with the pointer: it knows when the pointer is on it (`hot`), ticks as the
    /// pointer arrives, and clicks and acts the moment it is pressed, not when the press is let go.
    func key(_ hot: Binding<Bool>, action: @escaping () -> Void) -> some View {
        modifier(KeyInput(hot: hot, action: action))
    }
}

private struct KeyInput: ViewModifier {
    @Binding var hot: Bool
    let action: () -> Void
    @State private var hovered = false
    @FocusState private var focused: Bool
    @Environment(\.isEnabled) private var enabled

    func body(content: Content) -> some View {
        content
            .onHover { inside in
                hovered = inside
                hot = enabled && (inside || focused)
                if inside, enabled { Sound.tick.play() }
            }
            .onLongPressGesture(minimumDuration: 0, perform: activate)
            .focusable(enabled, interactions: .activate)
            .focused($focused)
            .onChange(of: focused) { _, now in hot = enabled && (hovered || now) }
            .onChange(of: enabled) { _, now in hot = now && (hovered || focused) }
            .onKeyPress(keys: [.space, .return], phases: .down) { press in
                guard focused, enabled, press.modifiers.isEmpty else { return .ignored }
                activate()
                return .handled
            }
            .accessibilityRepresentation { Button(action: activate) { content } }
    }

    private func activate() {
        guard enabled else { return }
        Sound.press.play()
        action()
    }
}
