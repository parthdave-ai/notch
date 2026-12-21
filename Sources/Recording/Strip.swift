import SwiftUI

/// The strip shows both audio choices before recording and independent meters while live.
/// Start becomes Stop and a clock. Its left edge stays fixed on the screen. Everything
/// left of it sits in a slot as wide as it ever gets and hugs the key, so when the options fold away
/// the grip slides up to it. The window is a fixed see-through canvas that all of this happens inside.
struct Strip: View {
    let tools: Tools
    let session: Session
    private static let pictures = ["CAM": "FILM", "MIC": "DICT", "SOUND": "SOUND", "CLICKS": "CLICKS"]
    private static let labels = ["CAM": "Camera overlay", "MIC": "Microphone · Your voice", "SOUND": "Computer audio · What your Mac plays", "CLICKS": "Show clicks"]
    static let fold: CGFloat = 2 + 3 * 24                                   // the three shape keys that unfold beside the camera key
    static let option: CGFloat = 28 + 2                                     // one option's key and the gap beside it
    private static let audioKey: CGFloat = 56
    private static let slot: CGFloat = 4 + 18 + 2 * 28 + 2 * audioKey + 3 * 2 + fold + 9   // the edge, the grip, four options with their gaps, the shape keys, the line after them
    static let width = slot + 28 + 60 + 9 + 4                        // and then the block at its widest ("9:59:59"), and the edge

    var body: some View {
        let started = session.started
        HStack(spacing: 0) {
            HStack(spacing: 0) {
                // The grip: six grey dots that say "drag here". In fact anything in the strip that is not a key drags it.
                VStack(spacing: 2) {
                    ForEach(0..<3, id: \.self) { _ in
                        HStack(spacing: 2) { Rectangle().frame(width: 2, height: 2); Rectangle().frame(width: 2, height: 2) }
                    }
                }
                .foregroundStyle(gray).padding(.leading, 5).padding(.trailing, 7)

                if session.requestedAt == nil {
                    // 2pt between the options, as between the segments of a gauge: two that are on stay two blocks.
                    HStack(spacing: 2) {
                        ForEach(session.offered, id: \.self) { option in
                            Key(on: session.switchedOn.contains(option), lit: true) { session.toggle(option) } label: {
                                if option == "MIC" || option == "SOUND" {
                                    HStack(spacing: 0) {
                                        cell(Strip.pictures[option]!)
                                        Text(option == "MIC" ? "MIC" : "MAC").font(mono(10)).padding(.trailing, 5)
                                    }.frame(width: Strip.audioKey)
                                } else { cell(Strip.pictures[option]!) }
                            }
                                .accessibilityLabel(Strip.labels[option] ?? option)
                                .accessibilityValue(session.switchedOn.contains(option) ? "On" : "Off")
                                .help((Strip.labels[option] ?? option) + (session.switchedOn.contains(option) ? " · On" : " · Off"))
                            if option == "CAM", session.switchedOn.contains("CAM") {
                                // The camera's shape, asked for the moment it is switched on: rectangle, square or circle.
                                HStack(spacing: 0) {
                                    ForEach(0..<3, id: \.self) { shape in
                                        Key(on: session.shape == shape, lit: true) { session.reshape(shape) } label: {
                                            Glyph(name: ["WIDE", "SQUARE", "ROUND"][shape]).frame(width: 24, height: 22)
                                        }
                                        .accessibilityLabel(["Rectangular camera", "Square camera", "Circular camera"][shape])
                                    }
                                }
                                .overlay { Outline().allowsHitTesting(false) }
                                .transition(.opacity)
                            }
                        }
                    }
                    Rectangle().fill(unlit).frame(width: 1, height: 14).padding(.horizontal, 4)
                } else if started != nil, session.paused == nil {
                    AudioMeters(session: session)
                    Key { session.pause() } label: { cell("PAUSE") }.accessibilityLabel("Pause recording").help("Pause recording").padding(.trailing, 2)
                } else if started != nil {
                    // Paused: the triangle carries on. It is lit, because it is the key to press next.
                    Key(on: true, lit: true) { session.pause() } label: { cell("PLAY") }.accessibilityLabel("Resume recording").help("Resume recording").padding(.trailing, 2)
                }
            }
            .frame(height: 22)   // as tall as a key, also when little is left in it
            .padding([.leading, .vertical], 4)
            .background(.black)
            .frame(width: Strip.slot, alignment: .trailing)

            HStack(spacing: 2) {
                Main(session: session) { tools.run(.rec) }
                if session.requestedAt == nil { Key { tools.cancel() } label: { cell("X") }.accessibilityLabel("Cancel recording").help("Cancel recording") }
            }
            .padding([.trailing, .vertical], 4)
            .background(.black)
        }
        .font(mono(11)).tracking(1).foregroundStyle(.white).lineLimit(1).fixedSize()
        .animation(spring, value: session.requestedAt != nil)
        .animation(spring, value: session.switchedOn.contains("CAM"))   // the shape keys unfold
        .gesture(
            DragGesture(minimumDistance: 2)
                .onChanged { _ in session.dragStrip() }
                .onEnded { _ in session.endDragStrip() }
        )   // moves the strip on the first press without activating Notch or stealing keyboard focus
        .frame(maxWidth: .infinity, alignment: .leading)   // the rest of the canvas is empty, and clicks there fall through
    }
}

/// A disabled source always reads OFF. An interruption keeps the same width as a live meter.
private struct AudioMeters: View {
    let session: Session

    var body: some View {
        HStack(spacing: 10) {
            meter("MIC", session.micMeter, enabled: session.switchedOn.contains("MIC"), detail: session.inputName)
            meter("MAC", session.macMeter, enabled: session.switchedOn.contains("SOUND"), detail: "Computer audio")
        }.padding(.horizontal, 7)
    }

    private func meter(_ label: String, _ reading: Session.Meter, enabled: Bool, detail: String) -> some View {
        let status: String
        if !enabled { status = "OFF" }
        else if reading.state == .silent { status = "SILENT" }
        else if reading.state == .missing { status = "RETRY" }
        else { status = "" }
        return HStack(spacing: 5) {
            Text(label).foregroundStyle(enabled ? .white : gray)
            Group {
                if status.isEmpty {
                    HStack(spacing: 2) {
                        ForEach(0..<8, id: \.self) { step in
                            Rectangle().fill(reading.level * 8 > Double(step) ? Color.white : unlit)
                                .frame(width: 3, height: 10)
                        }
                    }
                } else {
                    Text(status).foregroundStyle(enabled ? amber : gray).tracking(0)
                }
            }.frame(width: 40, alignment: .leading)
        }
        .font(mono(10)).tracking(0.5).frame(height: 22)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label == "MIC" ? "Microphone " + detail : detail)
        .accessibilityValue(status.isEmpty ? String(Int(reading.level * 100)) + "%" : status)
        .help(detail + (status.isEmpty ? "" : " · " + status))
    }
}

/// A recording's clock: the time since `started`, standing still at `paused`. Since a pause moves
/// `started` later when it ends, this is always the length the file will have.
struct RecordingClock: View {
    let started: Date, paused: Date?

    var body: some View {
        if let paused { Text(Format.duration(Int(paused.timeIntervalSince(started)))) }
        else {
            TimelineView(.periodic(from: started, by: 1)) { now in
                Text(Format.duration(Int(now.date.timeIntervalSince(started))))
            }
        }
    }
}

/// One picture at the size of a key.
private func cell(_ glyph: String) -> some View { Glyph(name: glyph).frame(width: 28, height: 22) }

/// The key that starts the recording and, in the same place, the block that stops it.
/// Before: a red dot in a red outline. While recording it widens into a block with the stop square
/// and the clock. Paused, it is white and still, with the resume key beside it.
private struct Main: View {
    let session: Session
    let action: () -> Void
    @State private var hot = false

    var body: some View {
        let started = session.started, idle = session.requestedAt == nil, live = started != nil && session.paused == nil
        HStack(spacing: 0) {
            cell(idle ? "REC" : "STOP")
            if let started {
                RecordingClock(started: started, paused: session.paused).font(mono(13)).tracking(0.5)
                    .foregroundStyle(live ? .white : hot ? .black : gray)
                    .frame(minWidth: 42, alignment: .trailing).padding(.trailing, 9)   // room for "59:59", so nothing shifts at ten minutes
            } else if !idle {
                Text("STARTING").font(mono(10)).padding(.trailing, 7)
            }
        }
        .foregroundStyle(idle ? (hot ? .white : red) : live || !hot ? .white : .black)
        .background(alignment: .bottom) {
            if live {
                red
            } else if hot {
                idle ? red : Color.white   // under the pointer: red before the start, white during a pause
            }
        }
        .overlay { Outline(color: idle ? red : live && !hot ? red : .white) }
        .contentShape(Rectangle())
        .key($hot, action: action)
        .accessibilityLabel(idle ? "Start recording" : started == nil ? "Cancel recording startup" : "Stop recording")
        .help(idle ? "Start recording" : started == nil ? "Cancel recording startup" : "Stop recording")
    }
}
