import SwiftUI

/// The active choice stays with its drop when a new drag or dictation temporarily covers it.
struct Sizes: View {
    let shrink: Shrink
    let video: Shrink.Video
    let transcribe: Transcribe
    @State private var choseAt = Date.distantPast

    var body: some View {
        let canTranscribe = !Prefs.isSwitchedOff("SCRIBE")
        let issue = canTranscribe ? transcribe.model.provider.setupIssue : nil
        let sizing = video.choosing || !canTranscribe
        let batch = video.files.count > 1
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                if sizing && canTranscribe {
                    Button { shrink.chooseSize(video.id, showing: false) } label: {
                        Image(systemName: "chevron.left").frame(width: 22, height: 30)
                    }.buttonStyle(.plain).accessibilityLabel("Back to video actions")
                }
                caption(Text(batch ? "\(video.files.count) FILES" : video.file.lastPathComponent))
                    .lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                if !shrink.pending.isEmpty { caption(Text("+\(shrink.pending.count) MORE")).fixedSize() }
                else if !batch { caption(Text(now)).fixedSize() }
                Button { shrink.dismiss(video.id) } label: {
                    Image(systemName: "xmark").frame(width: 26, height: 32).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("Dismiss this drop")
            }
            .padding(.leading, 18).padding(.trailing, 10)
            .frame(height: 36)
            hairline
            if sizing && video.unreadable {
                Text("CANNOT READ VIDEO").font(mono(11)).frame(height: 44)
            } else if sizing {
                VStack(spacing: 0) {
                    ForEach(Array(Preset.allCases.enumerated()), id: \.element) { place, preset in
                        let weight = video.sizes[preset]
                        Choice(name: preset.name, detail: detail(preset), weight: weight, unavailable: video.unavailableEstimates.contains(preset), saved: weight.map { Preset.saved($0, of: video.bytes) } ?? 0, first: place == 0, batch: batch) {
                            guard Date().timeIntervalSince(choseAt) >= 0.15 else { return }
                            shrink.compress(preset, for: video.id)
                        }
                        .frame(height: 34)
                    }
                }
            } else {
                HStack(spacing: 0) {
                    Tile(action: { shrink.transcribe(video.id, with: transcribe) }) {
                        face("SCRIBE", "TRANSCRIBE")
                    }
                    .disabled(issue != nil).opacity(issue == nil ? 1 : 0.4)
                    Tile(last: true, action: {
                        choseAt = Date()
                        withAnimation(spring) { shrink.chooseSize(video.id, showing: true) }
                    }) {
                        face("SMALL", batch ? "COMPRESS \(video.movies.count) VIDEO" + (video.movies.count == 1 ? "" : "S") : "COMPRESS")
                    }
                    .disabled(video.unreadable).opacity(video.unreadable ? 0.4 : 1)
                }
                .frame(height: 75)
            }
            if let issue, !sizing {
                Text(issue).font(mono(11)).foregroundStyle(gray).padding(.bottom, 10)
            }
        }
        .frame(width: panelWidth)
        .foregroundStyle(.white)
        .task(id: sizing && video.facts != nil ? video.id : nil) {
            if sizing && video.facts != nil { await shrink.estimateSizes(for: video.id) }
        }
    }

    private var now: String {
        guard let facts = video.facts else { return video.unreadable ? "VIDEO UNAVAILABLE" : "READING…" }
        let picture = Preset.label(width: Int(facts.size.width), height: Int(facts.size.height))
        return [picture, Format.duration(Int(facts.seconds)), Format.fileSize(video.bytes)].joined(separator: " · ")
    }

    private func detail(_ preset: Preset) -> String {
        guard let facts = video.facts else {
            return switch preset {
            case .best: "ORIGINAL DIMENSIONS"
            case .balanced: "UP TO 1080P"
            case .whatsapp: "CHAT VIDEO"
            }
        }
        let plan = preset.plan(size: facts.size, seconds: facts.seconds, sound: facts.sound, audioBits: facts.audioBits)
        let picture = Preset.label(width: plan.width, height: plan.height)
        return switch preset {
        case .best: picture + " · LOOKS THE SAME"
        case .balanced: "UP TO " + picture
        case .whatsapp: "UP TO " + picture + (plan.fits ? " · CHAT VIDEO" : " · OVER SIZE LIMIT")
        }
    }
}

/// One size in the list: its name, what it keeps in grey, then what the copy would weigh and how much smaller that
/// is. Sampled estimates are advisory. The actual export determines whether a smaller copy is saved.
private struct Choice: View {
    let name: String, detail: String
    let weight: Int?   // the copy's weight, in bytes; nil while it is being worked out
    let unavailable: Bool
    let saved: Int     // how much smaller that is, in percent
    let first: Bool, batch: Bool
    let action: () -> Void
    @State private var hot = false

    var body: some View {
        HStack(spacing: 12) {
            Text(name).frame(width: 70, alignment: .leading)
            Text(detail).foregroundStyle(hot ? .black : gray)
            Spacer(minLength: 0)
            if let weight, saved > 0 {
                Text("≈" + Format.fileSize(weight))
                Text("−\(saved)%").foregroundStyle(hot ? .black : gray).frame(width: 40, alignment: .trailing)
            } else if !batch {
                Text(unavailable ? "SIZE UNKNOWN" : weight == nil ? "· · ·" : "LOW EST. GAIN").foregroundStyle(hot ? .black : gray)
            }
        }
        .font(mono(11)).tracking(1).lineLimit(1)
        .padding(.horizontal, 18)
        .frame(maxHeight: .infinity)
        .foregroundStyle(hot ? .black : .white)
        .background(hot ? .white : .clear)
        .overlay(alignment: .top) { if !first { Rectangle().fill(unlit).frame(height: 0.5) } }
        .contentShape(Rectangle())
        .key($hot, action: action)
    }
}

/// What the notch shows once the copy is made: beside the notch, what the copy weighs and how much smaller that is;
/// on the other side, the key that shows it in the Finder. One line, no taller than the notch. It goes when the key
/// is pressed, when the pointer has been and gone, or after half a minute.
struct Shrunk: View {
    let made: Shrink.Made
    let count: Int, attempted: Int
    let notch: CGSize
    let show: () -> Void
    static let wing: CGFloat = 136   // how far it reaches past the notch on each side: room for SHOW IN FINDER

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 8) {
                if attempted > 1 {
                    Text("\(count) OF \(attempted) SAVED")
                } else {
                    Text(Format.fileSize(made.bytes))
                    Text("−\(made.saved)%")
                        .padding(.leading, 5).padding(.trailing, 4).padding(.vertical, 3)
                        .foregroundStyle(.black).background(.white)
                }
            }
            .frame(width: Shrunk.wing)
            Color.clear.frame(width: notch.width)   // the notch itself: nothing can be drawn here
            Key(action: show) { plain(Text("SHOW IN FINDER")) }.frame(width: Shrunk.wing)
        }
        .font(mono(11)).tracking(1).foregroundStyle(.white).lineLimit(1)
        .frame(height: notch.height)
    }
}
