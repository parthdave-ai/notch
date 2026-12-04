import SwiftUI

/// All placements are confined to the illustrated desktop. Practice also works with the global feature switched off.
struct SnapGuide: View {
    let enabled: Bool
    let readiness: FeatureReadiness
    let hasTrackpad: Bool

    private static let lessons: [Place] = [.left, .right, .topLeft, .topRight, .lowLeft, .lowRight, .fill, .full, .minimize, .close]
    @State private var lesson: Place = .left
    @State private var placed: Place?
    @State private var candidate: Place?
    @State private var fingers: [CGPoint] = []
    @State private var message = ""
    @State private var demo: Task<Void, Never>?
    @State private var inputID = 0
    @State private var initiallyArmed = false
    @State private var practicing = false
    @State private var touchHaptic: SnapHaptic?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Menu {
                    ForEach(Self.lessons, id: \.self) { item in
                        Button(item.lessonTitle) { choose(item) }
                    }
                } label: { Text(lesson.lessonTitle).font(.system(size: 14, weight: .semibold)) }
                .fixedSize().accessibilityLabel("Practice gesture, " + lesson.lessonTitle)
                Spacer()
                Button { watch() } label: { Label("Watch", systemImage: "play.fill") }
                    .controlSize(.small).accessibilityLabel("Watch gesture")
            }

            GeometryReader { proxy in
                let sample = PracticeDesktop.windowRect(placed, in: proxy.size)
                ZStack(alignment: .topLeading) {
                    PracticeDesktop(placed: placed, candidate: candidate, practicing: practicing)
                    PracticeSurface(titleBar: placed == .close || placed == .minimize ? .zero :
                                        CGRect(x: sample.minX, y: sample.minY, width: sample.width, height: PracticeDesktop.titleHeight),
                                    initiallyArmed: initiallyArmed, desktopFilled: placed == .fill,
                                    filledDuringSwipe: {
                                        touchHaptic?.confirm()
                                        placed = .fill
                                        message = "Swipe up again for full screen"
                                    }, started: beginPractice,
                                    moved: updatePractice, finished: finishPractice, cancelled: cancelPractice)
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .id(inputID).accessibilityHidden(true)
                }
            }
            .frame(height: 148)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Practice desktop")
            .accessibilityValue(practicing ? "Practicing, " + (candidate?.lessonTitle ?? "ready") : placed?.lessonTitle ?? "Window centered")
            .accessibilityAction(named: Text("Demonstrate " + lesson.lessonTitle)) { watch() }

            HStack(spacing: 13) {
                PracticeTrackpad(fingers: fingers, direction: lesson.motion)
                    .frame(width: 90, height: 54).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(message.isEmpty ? "Click the desktop to practice" : message).font(.system(size: 13, weight: .semibold))
                    Text("Point at a real window’s title bar. " + lesson.instruction)
                        .font(.system(size: 12)).foregroundStyle(Color(white: 0.72))
                        .lineLimit(nil).fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack {
                Button("Reset") { reset() }
                Spacer()
                let last = lesson == Self.lessons.last
                Button(last ? "Start over" : "Next gesture") {
                    let index = Self.lessons.firstIndex(of: lesson) ?? 0
                    choose(Self.lessons[(index + 1) % Self.lessons.count])
                }
            }
            .controlSize(.small)
            if enabled, let issue = readiness.issue { caption(Text(issue)) }
            if enabled && !hasTrackpad {
                Text("Connect a trackpad to snap real windows. You can practice here with your pointer.")
                    .font(.system(size: 12)).foregroundStyle(Color(white: 0.72)).lineLimit(nil)
            }
        }
        .foregroundStyle(.white).padding(.horizontal, 8).padding(.bottom, 6)
        .onAppear { watch(audible: false) }
        .onDisappear { demo?.cancel(); demo = nil }
    }

    private func choose(_ next: Place) {
        reset()
        lesson = next
        initiallyArmed = true
        beginPractice(true)
    }

    private func reset() {
        demo?.cancel()
        demo = nil
        inputID += 1
        initiallyArmed = false
        placed = nil
        cancelPractice()
    }

    private func beginPractice(_ usingPointer: Bool) {
        touchHaptic = usingPointer ? nil : SnapHaptic()
        demo?.cancel()
        demo = nil
        if placed == .close || placed == .minimize { placed = nil }
        candidate = nil
        practicing = true
        fingers = [CGPoint(x: 0.38, y: 0.5), CGPoint(x: 0.62, y: 0.5)]
        message = usingPointer ? "Move to preview · Click to snap" : "Lift to snap"
    }

    private func cancelPractice() {
        touchHaptic = nil
        practicing = false
        candidate = nil
        fingers = []
        message = ""
    }

    private func updatePractice(_ target: Place?, _ contacts: [CGPoint]) {
        candidate = target
        fingers = contacts
    }

    private func finishPractice(_ target: Place?) {
        if target != nil { touchHaptic?.confirm() }
        cancelPractice()
        guard let target else { message = "Try a longer gesture"; return }
        withAnimation(reduceMotion ? nil : .easeOut(duration: SnapAppearance.settleDuration)) { placed = target }
        SnapSound.play(target)
        message = target == lesson ? "Got it · " + target.lessonTitle : "You got " + target.lessonTitle
    }

    private func watch(audible: Bool = true) {
        reset()
        let target = lesson
        demo = Task { @MainActor in
            let direction = target.motion
            func contacts(_ travel: CGFloat, gap: CGFloat = 0.12) -> [CGPoint] {
                [CGPoint(x: 0.5 - gap + direction.x * travel, y: 0.5 + direction.y * travel),
                 CGPoint(x: 0.5 + gap + direction.x * travel, y: 0.5 + direction.y * travel)]
            }
            let motion: Animation? = reduceMotion ? nil : .easeInOut(duration: 0.5)
            do {
                try Task.checkCancellation()
                message = "Watch the two fingers"
                fingers = contacts(0, gap: target == .close ? 0.23 : 0.12)
                try await Task.sleep(for: .milliseconds(400))
                withAnimation(motion) {
                    fingers = contacts(target == .full ? 0.13 : 0.27, gap: target == .close ? 0.065 : 0.12)
                    candidate = target == .full ? .fill : target
                    if target == .fill || target == .full { placed = .fill }
                }
                try await Task.sleep(for: .milliseconds(650))
                if target == .full {
                    message = "Pause, then push up again"
                    try await Task.sleep(for: .milliseconds(330))
                    withAnimation(motion) { fingers = contacts(0.32, gap: 0.12); candidate = .full }
                    try await Task.sleep(for: .milliseconds(550))
                }
                withAnimation(reduceMotion ? nil : .easeOut(duration: SnapAppearance.settleDuration)) {
                    placed = target
                    candidate = nil
                    fingers = []
                }
                if audible { SnapSound.play(target) }
                message = target.lessonTitle
                try await Task.sleep(for: .milliseconds(950))
                placed = nil
                message = ""
                demo = nil
            } catch { /* Changing lesson, starting practice or closing Settings ends the demonstration. */ }
        }
    }
}

extension Place {
    fileprivate var lessonTitle: String {
        switch self {
        case .left: "Left half"
        case .right: "Right half"
        case .topLeft: "Upper-left quarter"
        case .topRight: "Upper-right quarter"
        case .lowLeft: "Lower-left quarter"
        case .lowRight: "Lower-right quarter"
        case .fill: "Fill desktop"
        case .full: "Full screen"
        case .minimize: "Minimize"
        case .close: "Close"
        }
    }

    fileprivate var instruction: String {
        switch self {
        case .left: "Swipe left with two fingers, then lift."
        case .right: "Swipe right with two fingers, then lift."
        case .topLeft: "Swipe up and left, then lift."
        case .topRight: "Swipe up and right, then lift."
        case .lowLeft: "Swipe down and left, then lift."
        case .lowRight: "Swipe down and right, then lift."
        case .fill: "Swipe up with two fingers to fill the desktop."
        case .full: "Swipe up once to fill the desktop. Swipe up again to enter full screen. You can keep both fingers down and pause between pushes."
        case .minimize: "Swipe down, then lift."
        case .close: "Pinch two fingers inward, then lift."
        }
    }

    fileprivate var motion: CGPoint {
        switch self {
        case .fill, .full: CGPoint(x: 0, y: -1)
        case .minimize: CGPoint(x: 0, y: 1)
        case .close: .zero
        default: CGPoint(x: (unit.midX - 0.5) * 4, y: (unit.midY - 0.5) * 4)
        }
    }
}

struct PracticeDesktop: View {
    let placed: Place?
    let candidate: Place?
    let practicing: Bool
    static let titleHeight: CGFloat = 22
    private static let wallpaper = NSImage(named: "PreviewCoast")

    static func windowRect(_ place: Place?, in size: CGSize) -> CGRect {
        let room = CGRect(origin: .zero, size: size).insetBy(dx: 4, dy: 4)
        if place == .full { return CGRect(origin: .zero, size: size) }
        if let place { return place.frame(in: room) }
        let unit = CGRect(x: 0.23, y: 0.16, width: 0.54, height: 0.68)
        return CGRect(x: room.minX + unit.minX * room.width, y: room.minY + unit.minY * room.height,
                      width: unit.width * room.width, height: unit.height * room.height)
    }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let window = Self.windowRect(placed, in: size)
            // The practice window's traffic lights are one third of their desktop diameter.
            let desktopRadius = SnapAppearance.desktopRadius / 3
            let windowShape = RoundedRectangle(cornerRadius: placed == .full ? 0 : desktopRadius, style: .continuous)
            ZStack(alignment: .topLeading) {
                Color(white: 0.12)
                if let wallpaper = Self.wallpaper {
                    Image(nsImage: wallpaper).resizable().scaledToFill()
                        .frame(width: size.width, height: size.height).clipped().opacity(0.72)
                }
                if placed == .minimize {
                    Image(systemName: "macwindow").frame(width: 29, height: 23)
                        .background(.black.opacity(0.85), in: RoundedRectangle(cornerRadius: 5))
                        .position(x: size.width / 2, y: size.height - 15)
                } else if placed != .close {
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(spacing: 3) {
                            ForEach(0..<3) { _ in Circle().fill(.white.opacity(0.45)).frame(width: 4, height: 4) }
                            Spacer()
                            Text("Practice window").font(.system(size: 9, weight: .medium))
                            Spacer()
                        }
                        .padding(.horizontal, 7).frame(height: Self.titleHeight).background(Color(white: practicing ? 0.32 : 0.23))
                        VStack(alignment: .leading, spacing: 5) {
                            Text("Notes").font(.system(size: 12, weight: .semibold))
                            Capsule().fill(.white.opacity(0.23)).frame(width: window.width * 0.46, height: 2)
                            Capsule().fill(.white.opacity(0.13)).frame(width: window.width * 0.31, height: 2)
                        }
                        .padding(8)
                    }
                    .frame(width: window.width, height: window.height, alignment: .topLeading)
                    .background(Color(white: 0.105)).clipShape(windowShape)
                    .overlay { windowShape.strokeBorder(.white.opacity(practicing ? 0.8 : 0.35)) }
                    .shadow(color: .black.opacity(0.4), radius: 3, y: 2)
                    .offset(x: window.minX, y: window.minY)
                }
                if let candidate {
                    let frame = candidate == .close ? window : Self.windowRect(candidate, in: size)
                    let radius = SnapAppearance.radius(for: candidate, sourceIsFullScreen: placed == .full, desktopRadius: desktopRadius)
                    let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
                    shape.strokeBorder(Color(nsColor: candidate.color),
                                       style: StrokeStyle(lineWidth: SnapAppearance.lineWidth, dash: SnapAppearance.dash))
                        .background(shape.fill(.white.opacity(SnapAppearance.fillOpacity))).frame(width: frame.width, height: frame.height)
                        .offset(x: frame.minX, y: frame.minY)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 9))
            .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(.white.opacity(0.26)) }
        }
    }
}

struct PracticeTrackpad: View {
    let fingers: [CGPoint]
    let direction: CGPoint

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                RoundedRectangle(cornerRadius: 7)
                    .fill(LinearGradient(colors: [Color(white: 0.24), Color(white: 0.13)], startPoint: .topLeading, endPoint: .bottomTrailing))
                RoundedRectangle(cornerRadius: 7).strokeBorder(.white.opacity(0.42))
                let idle = fingers.isEmpty
                let points = idle ? [CGPoint(x: 0.39, y: 0.54), CGPoint(x: 0.61, y: 0.49)] : fingers
                ForEach(points.indices, id: \.self) { i in
                    Capsule().fill(.white.opacity(idle ? 0.30 : 0.82)).frame(width: 10, height: 15)
                        .overlay { Capsule().strokeBorder(.white.opacity(0.5)) }
                        .position(x: 6 + points[i].x * (proxy.size.width - 12),
                                  y: 8 + points[i].y * (proxy.size.height - 16))
                }
                if idle {
                    Image(systemName: direction == .zero ? "arrow.left.and.right" : "arrow.right")
                        .font(.system(size: 8, weight: .bold))
                        .rotationEffect(.radians(atan2(direction.y, direction.x)))
                        .position(x: proxy.size.width * 0.80, y: proxy.size.height * 0.24)
                }
            }
        }
    }
}
