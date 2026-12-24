import SwiftUI

/// The user's own photo behind the first page. It loses its sharpness towards the text and ends in the colour of the page.
struct IntroPhoto: View {
    var body: some View {
        GeometryReader { space in
            let width = space.size.width, height = (space.size.height + space.safeAreaInsets.top + space.safeAreaInsets.bottom) * 0.66
            let picture = Image("intro-photo").resizable().scaledToFill().frame(width: width, height: height, alignment: .bottom).clipped()
            ZStack {
                picture
                picture.blur(radius: 26, opaque: true).mask { LinearGradient(stops: [.init(color: .clear, location: 0.4), .init(color: .black, location: 0.75)], startPoint: .top, endPoint: .bottom) }
            }
            .mask { LinearGradient(stops: [.init(color: .black, location: 0.55), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom) }
            .ignoresSafeArea()
        }
        .accessibilityHidden(true).allowsHitTesting(false)
    }
}

/// Where the user is in the introduction. The current page has a longer mark.
struct IntroProgress: View {
    let page: Int, count: Int

    var body: some View {
        HStack(spacing: 5) {
            ForEach(0..<count, id: \.self) { index in
                Capsule().fill(index <= page ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.primary.opacity(0.18))).frame(width: index == page ? 22 : 6, height: 6)
            }
        }
        .animation(.move, value: page)
        .accessibilityElement().accessibilityLabel("Step \(page + 1) of \(count)")
    }
}

/// Lets something float in after a moment.
private struct FloatIn: ViewModifier {
    let delay: Double
    @State private var isHere = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.opacity(isHere ? 1 : 0).offset(y: isHere || reduceMotion ? 0 : 28).scaleEffect(isHere || reduceMotion ? 1 : 0.94)
            .onAppear { withAnimation(.move.delay(delay)) { isHere = true } }
    }
}

extension View {
    func floatsIn(after delay: Double) -> some View { modifier(FloatIn(delay: delay)) }
}

// MARK: Previews of the real thing

/// A notification as iOS shows it.
struct NotificationPreview: View {
    let title: String, text: String

    var body: some View {
        HStack(spacing: 11) {
            AppMark(icon: .coral, size: 40)
            VStack(alignment: .leading, spacing: 1) {
                HStack { Text(title).font(.subheadline.weight(.semibold)); Spacer(minLength: 4); Text("now").font(.caption).foregroundStyle(.secondary) }
                Text(text).font(.subheadline).lineLimit(2)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .glass(in: .rect(cornerRadius: 24)).accessibilityElement(children: .combine)
    }
}

/// The clock of a recording that seems to run. It really counts.
private struct RunningTime: View {
    let start: Date
    var body: some View { Text(timerInterval: start...start.addingTimeInterval(86_400), countsDown: false).monospacedDigit().multilineTextAlignment(.trailing).lineLimit(1) }
}

/// The clip of the hand on the recorder. Its own frame is mostly empty, so only the part with the recorder is shown, as large as it fits.
struct HoldVideo: View {
    let model: RecorderModel
    private static let whole = CGSize(width: 530, height: 1152), part = CGRect(x: 0, y: 330, width: 530, height: 700)

    var body: some View {
        GeometryReader { space in
            let scale = min(space.size.width / Self.part.width, space.size.height / Self.part.height)
            LoopingVideo(name: "start-\(model.rawValue)")
                .frame(width: Self.whole.width * scale, height: Self.whole.height * scale)
                .offset(y: (Self.whole.height / 2 - Self.part.midY) * scale)
                .frame(width: Self.part.width * scale, height: Self.part.height * scale).clipped()
                // The clip itself ends at the edge of the recorder, which looked cut off.
                .mask { LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.09), .init(color: .black, location: 0.96), .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing) }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .accessibilityHidden(true)
    }
}

/// A recorded meeting as it looks once it was written down: the sound, who said what and when, and the summary.
struct TranscriptPreview: View {
    /// How loud it was, and who spoke.
    private static let sound: [(height: Double, isFirst: Bool)] = (0..<44).map { index in
        let wave = sin(Double(index) * 1.7) * cos(Double(index) * 0.6)
        return (0.25 + 0.75 * abs(wave), index < 19 || (27..<35).contains(index))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: "play.fill").font(.subheadline).onAccent().frame(width: 40, height: 40).background(.tint, in: .circle)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Team meeting").font(.headline)
                    Text(verbatim: "\(tr("Today")) · \(Duration.seconds(42 * 60).formatted(.units(allowed: [.minutes], width: .abbreviated).locale(AppLanguage.current.locale)))").font(.footnote).foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 0) {
                ForEach(Self.sound.indices, id: \.self) { index in
                    Capsule().fill(Self.sound[index].isFirst ? Color.orange : Color.teal).frame(width: 3, height: 26 * Self.sound[index].height).frame(maxWidth: .infinity)
                }
            }
            .frame(height: 26)
            line("Anna", "intro-anna", "12:04", tr("Can we ship it on Friday?"), .orange)
            line("Ben", "intro-ben", "12:09", tr("Yes. I'll send the offer today."), .teal)
            HStack(alignment: .firstTextBaseline, spacing: 9) {
                Image(systemName: "sparkles").foregroundStyle(.tint)
                Text("The team ships on Friday. Ben sends the offer today.").fixedSize(horizontal: false, vertical: true)
            }
            .font(.subheadline).padding(12).frame(maxWidth: .infinity, alignment: .leading).background(Color.primary.opacity(0.06), in: .rect(cornerRadius: 16))
        }
        .padding(18).cardSurface().shadow(color: .black.opacity(0.18), radius: 24, y: 12).accessibilityElement(children: .combine)
    }

    private func line(_ name: String, _ face: String, _ time: String, _ text: String, _ color: Color) -> some View {
        HStack(alignment: .top, spacing: 11) {
            Image(face).resizable().scaledToFill().frame(width: 36, height: 36).clipShape(.circle).overlay { Circle().strokeBorder(color, lineWidth: 2) }
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) { Text(verbatim: name).fontWeight(.semibold).foregroundStyle(color); Text(verbatim: time).foregroundStyle(.secondary).monospacedDigit() }.font(.footnote)
                Text(text).font(.subheadline)
            }
        }
    }
}

/// What a permission is good for, shown as it looks later.
struct PermissionPreview: View {
    let item: Permission
    @Environment(Recorder.self) private var recorder

    var body: some View {
        Group {
            switch item {
            case .bluetooth:
                HStack(spacing: 12) {
                    HStack(spacing: -1) { BatteryBar(level: 80, height: 24); AppIcon(recorder.model.glyph, size: 30) }
                    VStack(alignment: .leading, spacing: 1) { Text(recorder.model.name).font(.headline); Text("Connected").font(.subheadline).foregroundStyle(.secondary) }
                    Spacer(minLength: 0)
                    Image(systemName: "checkmark.circle.fill").font(.title2).foregroundStyle(.green)
                }
                .padding(.horizontal, 18).padding(.vertical, 12).glass(in: .capsule)
            case .microphone:
                HStack(spacing: 12) {
                    Text("What did we decide?")
                    Spacer(minLength: 0)
                    Image(systemName: "waveform").foregroundStyle(.tint).symbolEffect(.variableColor.iterative)
                    Image(systemName: "mic.fill").font(.subheadline).onAccent().frame(width: 36, height: 36).background(.tint, in: .circle)
                }
                .padding(.leading, 20).padding(.trailing, 9).padding(.vertical, 9).glass(in: .capsule)
            case .notifications: NotificationPreview(title: tr("Your note is ready"), text: tr("Team meeting"))
            case .network:
                HStack(spacing: 16) {
                    Image(systemName: "iphone")
                    HStack(spacing: 6) { ForEach(0..<3) { _ in Circle().fill(.tint).frame(width: 5, height: 5) } }
                    Image(systemName: "wifi").foregroundStyle(.tint)
                    HStack(spacing: 6) { ForEach(0..<3) { _ in Circle().fill(.tint).frame(width: 5, height: 5) } }
                    Image(systemName: "laptopcomputer")
                }
                .font(.title).padding(.horizontal, 26).padding(.vertical, 14).glass(in: .capsule)
            case .activities:
                HStack(spacing: 10) {
                    Image(systemName: "mic.fill").foregroundStyle(.red)
                    Text("Recording").font(.headline)
                    Spacer(minLength: 0)
                    Text(timerInterval: .now...Date.now.addingTimeInterval(86_400), countsDown: false).font(.title3.weight(.semibold)).monospacedDigit().multilineTextAlignment(.trailing).frame(width: 70)
                }
                .padding(.horizontal, 20).padding(.vertical, 14).glass(in: .rect(cornerRadius: 24))
            }
        }
        .frame(maxWidth: .infinity).frame(minHeight: 76)
        .id(item).transition(.rise)
        .accessibilityHidden(true)
    }
}

/// Soft waves that leave the recorder, quick while the app looks for it and calm once it is there.
struct RecorderWaves: View {
    let isSearching: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { time in
            let now = time.date.timeIntervalSinceReferenceDate
            ZStack {
                Circle().fill(.tint.opacity(0.16)).blur(radius: 46).padding(70).scaleEffect(reduceMotion ? 1 : 1 + sin(now * 1.3) * 0.07)
                ForEach(0..<4) { index in
                    let part = ((reduceMotion ? 0 : now / (isSearching ? 3.2 : 7)) + Double(index) / 4).truncatingRemainder(dividingBy: 1)
                    Circle().stroke(.tint, lineWidth: 10 * (1 - part) + 1).blur(radius: 3 + part * 7).scaleEffect(0.4 + part * 0.85).opacity(sin(part * .pi) * (isSearching ? 0.5 : 0.3))
                }
            }
        }
        .accessibilityHidden(true)
    }
}
