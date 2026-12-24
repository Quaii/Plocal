import AVFoundation
import SwiftUI

/// The recorders the app has pictures and videos for.
enum RecorderModel: String, CaseIterable, Identifiable {
    case notepro, note, notepins, notepin
    var id: String { rawValue }

    var name: String {
        switch self { case .notepro: "Note Pro"; case .note: "Note"; case .notepins: "NotePin S"; case .notepin: "NotePin" }
    }
    var colors: [String] {
        switch self { case .notepro: ["black", "silver"]; case .note: ["silver", "black", "blue", "rose"]; default: ["silver", "black", "rose"] }
    }
    var glyph: ImageResource { ImageResource(name: "ic-\(rawValue)", bundle: .main) }
}

struct RecorderPhoto: View {
    let model: RecorderModel, color: String
    var body: some View {
        Image("device-\(model.rawValue)-\(color)").resizable().scaledToFit().accessibilityHidden(true)
    }
}

/// What a serial number says about its recorder. The first three characters are the model, and one of the next two is the color.
struct RecorderKind: Equatable {
    let model: RecorderModel, color: String

    init?(serial: String) {
        let parts = Array(serial.uppercased())
        guard parts.count >= 5 else { return nil }
        switch String(parts[0..<3]) {
        // The 883 is a newer Note Pro.
        case "881", "883": model = .notepro; color = parts[3] == "1" ? "silver" : "black"
        case "882", "880": model = parts[2] == "2" ? .notepins : .notepin; color = ["1": "silver", "2": "rose"][parts[3]] ?? "black"
        case "888": model = .note; color = ["2": "silver", "3": "rose", "4": "blue"][parts[4]] ?? "black"
        default: return nil
        }
    }
}

/// The recorders on a wheel without an end. The one in front is the chosen one, and its neighbours look out on both sides.
struct RecorderCarousel: View {
    @Environment(Recorder.self) private var recorder
    /// Counts on in both directions, so the wheel never has to jump back.
    @State private var position = 0
    @State private var pull: CGFloat = 0

    private static func model(at place: Int) -> RecorderModel {
        let all = RecorderModel.allCases
        return all[((place % all.count) + all.count) % all.count]
    }

    var body: some View {
        VStack(spacing: 14) {
            GeometryReader { space in
                let step = space.size.width * 0.45
                let turned = Double(position) - pull / step
                ZStack {
                    ForEach(Int(turned.rounded()) - 3...Int(turned.rounded()) + 3, id: \.self) { place in
                        let away = Double(place) - turned, side = min(abs(away), 2)
                        let model = Self.model(at: place)
                        RecorderPhoto(model: model, color: recorder.model == model ? recorder.color : model.colors[0])
                            .shadow(color: .black.opacity(0.26), radius: 18, y: 14)
                            .frame(width: space.size.width * 0.56, height: max(0, space.size.height - 40))
                            .scaleEffect(1 - side * 0.4).rotationEffect(.degrees(away * 7)).blur(radius: side * 2)
                            .opacity(max(0, 1 - side * 0.55)).offset(x: away * step, y: side * side * 16).zIndex(-side)
                            .onTapGesture { turn(to: place) }
                    }
                }
                .frame(width: space.size.width, height: space.size.height).contentShape(.rect)
                .gesture(
                    DragGesture(minimumDistance: 12)
                        .onChanged { pull = $0.translation.width }
                        .onEnded { drag in
                            // A quick flick goes on to the next one.
                            let wanted = Double(position) - drag.predictedEndTranslation.width / step
                            turn(to: min(max(Int(wanted.rounded()), position - 2), position + 2))
                        }
                )
                .overlay(alignment: .bottom) { Dial(turned: turned).frame(height: 44).offset(y: 14) }
            }
            Text(recorder.model.name).font(.title2.bold()).contentTransition(.interpolate).padding(.top, 6).padding(.bottom, 8)
        }
        // The wheel always turns the same way, also in right-to-left languages.
        .environment(\.layoutDirection, .leftToRight)
        .disabled(recorder.isSyncing).haptic(.selection, trigger: position)
        .accessibilityElement(children: .ignore).accessibilityLabel("Recorder").accessibilityValue(recorder.model.name)
        .accessibilityAdjustableAction { turn(to: position + ($0 == .increment ? 1 : -1)) }
        .onAppear { position = RecorderModel.allCases.firstIndex(of: recorder.model) ?? 0 }
        .onChange(of: recorder.model) { if Self.model(at: position) != recorder.model { position = RecorderModel.allCases.firstIndex(of: recorder.model) ?? 0 } }
    }

    private func turn(to place: Int) {
        withAnimation(.move) {
            position = place; pull = 0
            let model = Self.model(at: place)
            if model != recorder.model { recorder.choose(model, color: model.colors[0]) }
        }
    }
}

/// A piece of a dial that turns with the wheel. The long marks are the recorders, and the coloured one shows which is in front.
private struct Dial: View, Animatable {
    var turned: Double
    var animatableData: Double { get { turned } set { turned = newValue } }

    var body: some View {
        Canvas { canvas, size in
            let radius = size.width * 1.1, middle = CGPoint(x: size.width / 2, y: size.height - 8 - radius)
            let marks = 8.0, gap = 0.032
            let first = Int((turned * marks).rounded()) - 13
            for mark in first...first + 26 {
                let away = Double(mark) - turned * marks, angle = Double.pi / 2 - away * gap
                let isLong = mark % Int(marks) == 0, length = isLong ? 15.0 : 8.0
                let direction = CGPoint(x: cos(angle), y: sin(angle))
                var line = Path()
                line.move(to: CGPoint(x: middle.x + direction.x * (radius - length), y: middle.y + direction.y * (radius - length)))
                line.addLine(to: CGPoint(x: middle.x + direction.x * radius, y: middle.y + direction.y * radius))
                let near = max(0, 1 - abs(away) / 13), isFront = isLong && abs(away) < marks / 2
                canvas.opacity = isFront ? 1 : near * (isLong ? 0.7 : 0.35)
                canvas.stroke(line, with: isFront ? .style(.tint) : .style(.primary), style: StrokeStyle(lineWidth: isFront ? 3.5 : 2, lineCap: .round))
            }
        }
        .accessibilityHidden(true).allowsHitTesting(false)
    }
}

/// A silent, looping video from `Resources/Videos`. The clips are see-through around the recorder.
struct LoopingVideo: UIViewRepresentable {
    let name: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    final class PlayerView: UIView {
        override static var layerClass: AnyClass { AVPlayerLayer.self }
        var video: AVPlayerLayer { layer as! AVPlayerLayer }
        var looper: AVPlayerLooper?
        var name: String?
    }

    func makeUIView(context: Context) -> PlayerView {
        let view = PlayerView()
        view.video.videoGravity = .resizeAspect
        view.video.pixelBufferAttributes = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        return view
    }

    func updateUIView(_ view: PlayerView, context: Context) {
        guard view.name != name else { return }
        view.name = name
        guard let url = Bundle.main.url(forResource: name, withExtension: "mov") else { return }
        let player = AVQueuePlayer()
        player.isMuted = true
        player.preventsDisplaySleepDuringVideoPlayback = false
        view.looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: url))
        view.video.player = player
        if !reduceMotion { player.play() }
    }

    static func dismantleUIView(_ view: PlayerView, coordinator: ()) {
        view.video.player?.pause()
        view.looper?.disableLooping()
    }
}
