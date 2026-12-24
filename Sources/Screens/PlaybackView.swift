import SwiftUI

/// Audio with its transcript. The line being spoken is bright, the rest steps back.
struct TranscriptView: View {
    @Bindable var recording: Recording
    var startAt: Double?
    @State private var player = Player()
    @AppStorage("followTranscript") private var follow = true

    private var current: Int? { player.line(in: recording.segments) }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 32) {
                    if recording.segments.isEmpty {
                        ContentUnavailableView { Label("No transcript yet", image: "graph-transcript") } description: {
                            Text("You can start it on the note page.")
                        }
                            .padding(.top, 40)
                    }
                    TranscriptLines(recording: recording, player: player)
                }
                .padding(.horizontal, 28).padding(.top, 12).padding(.bottom, 40)
            }
            .onChange(of: current) { _, index in
                if follow, let index { withAnimation(.fade) { proxy.scrollTo(index, anchor: .center) } }
            }
        }
        .fadesUnderNavigationBar()
        .navigationTitle(recording.title).navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            PlayerControls(recording: recording, player: player, follow: $follow).frame(maxWidth: .infinity)
                .background {
                    VStack(spacing: 0) {
                        LinearGradient(colors: [Color(.systemBackground).opacity(0), Color(.systemBackground)], startPoint: .top, endPoint: .bottom).frame(height: 56)
                        Color(.systemBackground)
                    }
                    .padding(.top, -56).ignoresSafeArea(edges: .bottom).allowsHitTesting(false)
                }
        }
        .toolbar(.hidden, for: .tabBar)
        .onAppear {
            player.load(recording.fileURL)
            if let startAt, player.time == 0 { player.seek(startAt) }
        }
        .onDisappear { player.pause() }
    }
}

/// Every line that was spoken, used on the note's page and beside the player. A tap plays from there.
struct TranscriptLines: View {
    @Bindable var recording: Recording
    let player: Player
    @State private var naming: Speaker?

    private struct Speaker: Identifiable { let id: String }

    private var current: Int? { player.line(in: recording.segments) }

    var body: some View {
        // Only what is on screen is drawn, because hours of speech make thousands of lines.
        let marked = recording.markedLines
        LazyVStack(alignment: .leading, spacing: 32) {
            ForEach(Array(recording.segments.enumerated()), id: \.offset) { index, segment in line(segment, index: index, isMarked: marked.contains(index)) }
        }
        .sheet(item: $naming) { SpeakerSheet(recording: recording, speaker: $0.id) }
    }

    private func line(_ segment: Segment, index: Int, isMarked: Bool) -> some View {
        Button { player.load(recording.fileURL); player.seek(segment.start); player.play() } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 12) {
                    Button { naming = Speaker(id: segment.speaker) } label: {
                        Text(segment.speaker).foregroundStyle(.secondary).padding(.vertical, 6).contentShape(.rect)
                    }
                    .buttonStyle(.plain).accessibilityHint("Says who this is")
                    .padding(.vertical, -6)
                    Text(segment.start.paddedClock).monospaced().foregroundStyle(.tertiary)
                    if isMarked { Image(systemName: "flag.fill").font(.caption).foregroundStyle(.purple).accessibilityLabel("Marked") }
                }
                .font(.callout)
                Text(segment.text).font(.title3).lineSpacing(5).multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .opacity(current == nil || current == index ? 1 : 0.4)
            .animation(.fade, value: current)
            .overlay(alignment: .leading) { if isMarked { Capsule().fill(.purple).frame(width: 3).offset(x: -12) } }
            .reads(like: segment.text).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(isMarked ? tr("Remove mark") : tr("Mark as important"), systemImage: isMarked ? "flag.slash" : "flag") { recording.toggleMark(line: index) }
            Button("Who is \(segment.speaker)?", systemImage: "person") { naming = Speaker(id: segment.speaker) }
            Button("Copy text", systemImage: "doc.on.doc") { UIPasteboard.general.string = segment.text }
        }
        .id(index)
    }
}

private extension Player {
    /// The line being spoken, or nil before anything was played.
    func line(in segments: [Segment]) -> Int? {
        guard isPlaying || time > 0 else { return nil }
        return segments.lastIndex { $0.start <= time + 0.05 }
    }
}

/// What was marked as important, with the words that were being said. A tap plays it.
struct MarkedMoments: View {
    @Bindable var recording: Recording
    let player: Player

    var body: some View {
        let segments = recording.segments
        VStack(alignment: .leading, spacing: 14) {
            ForEach(recording.pins, id: \.self) { mark in
                Button { player.load(recording.fileURL); player.seek(max(0, mark - 2)); player.play() } label: {
                    HStack(spacing: 10) {
                        Capsule().fill(.purple).frame(width: 3)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(mark.paddedClock).font(.footnote).monospacedDigit().foregroundStyle(.secondary)
                            if let line = segments.last(where: { $0.start <= mark }) ?? segments.first { Text(line.text).lineLimit(3).multilineTextAlignment(.leading).reads(like: line.text) }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .fixedSize(horizontal: false, vertical: true).contentShape(.rect)
                }
                .buttonStyle(.plain).accessibilityHint("Plays this moment")
                .contextMenu { Button("Remove mark", systemImage: "flag.slash") { recording.pins.removeAll { $0 == mark } } }
            }
        }
    }
}

/// A small player for the note's page. It only shows once a line was tapped.
struct MiniPlayer: View {
    let recording: Recording
    let player: Player

    var body: some View {
        if let problem = player.problem {
            SoundProblemNote(problem: problem, recording: recording, player: player).padding(16).glass(in: .rect(cornerRadius: 24))
        } else if player.isPlaying || player.time > 0 {
            HStack(spacing: 12) {
                Button { player.toggle() } label: { Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.title3).frame(width: 44, height: 44).contentShape(.rect) }
                    .accessibilityLabel(player.isPlaying ? tr("Pause") : tr("Play"))
                Text(player.time.paddedClock)
                ProgressView(value: min(player.time / max(recording.duration, 0.1), 1)).accessibilityHidden(true)
                Text(recording.duration.paddedClock).foregroundStyle(.secondary)
                Button { player.pause(); player.seek(0) } label: { Image(systemName: "xmark").font(.subheadline.weight(.semibold)).frame(width: 44, height: 44).contentShape(.rect) }
                    .accessibilityLabel("Close")
            }
            .font(.footnote).monospacedDigit().buttonStyle(.plain)
            .padding(.horizontal, 8).frame(height: 52).glass(in: .capsule)
        }
    }
}

/// Says why there is nothing to play, and copies the sound again if the recorder still has it.
struct SoundProblemNote: View {
    let problem: SoundProblem
    let recording: Recording
    let player: Player
    @Environment(Recorder.self) private var recorder
    @State private var copying = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                Image(systemName: problem == .missing ? "speaker.slash" : problem == .locked ? "lock" : "exclamationmark.triangle")
                    .font(.title3).foregroundStyle(.secondary).frame(width: 28).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(problem.title).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.75)
                    Text(advice).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .combine)
            if copying {
                ProgressView(value: part)
            } else if isOnRecorder {
                Button(action: copy) {
                    Text("Copy from recorder").font(.subheadline.weight(.semibold)).onAccent().frame(maxWidth: .infinity).frame(height: 44).background(.tint, in: .capsule).contentShape(.capsule)
                }
                .buttonStyle(.plain).disabled(recorder.isSyncing)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // The sound may arrive by itself while this is open.
        .onChange(of: recorder.isSyncing) { if !recorder.isSyncing { player.load(recording.fileURL) } }
    }

    private var isOnRecorder: Bool { problem != .locked && recording.source == .recorder && recorder.isConnected && recorder.files.contains { $0.id == recording.key } }
    private var part: Double { if case .syncing(_, _, let progress) = recorder.state { progress } else { 0 } }

    private var advice: String {
        if copying { return tr("Copying from the recorder") }
        if problem == .locked { return tr("Unlock your iPhone and open this page again.") }
        if isOnRecorder { return tr("The recorder still has it.") }
        guard recording.source == .recorder else { return tr("Your note and transcript are still here.") }
        return recorder.isConnected ? tr("It is no longer on the recorder either. Your note and transcript are still here.") : tr("Connect the recorder to see whether it still has it.")
    }

    private func copy() {
        copying = true
        Task {
            if await recorder.bringBack(recording) { player.load(recording.fileURL) }
            copying = false
        }
    }
}

struct PlayerControls: View {
    @Bindable var recording: Recording
    let player: Player
    @Binding var follow: Bool

    var body: some View {
        if let problem = player.problem {
            SoundProblemNote(problem: problem, recording: recording, player: player).padding(.horizontal, 28).padding(.vertical, 16)
        } else {
            VStack(spacing: 22) {
                // Time runs from left to right in every language, as in other players.
                Timeline(recording: recording, player: player).environment(\.layoutDirection, .leftToRight)
                HStack(spacing: 8) {
                    Menu {
                        ForEach([Float(0.75), 1, 1.25, 1.5, 2], id: \.self) { rate in Button("\(rate.formatted())x") { player.rate = rate } }
                    } label: { Text("\(player.rate.formatted())x").font(.body.weight(.medium)).lineLimit(1).frame(maxWidth: .infinity, minHeight: 60).contentShape(.rect) }
                    .accessibilityLabel("Speed")
                    GlassGroup(spacing: 0) {
                        HStack(spacing: 8) {
                            skip(-5, icon: "gobackward.5", label: tr("Back 5 seconds"))
                            Button { player.toggle() } label: {
                                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.title)
                                    .contentTransition(.symbolEffect(.replace)).frame(width: 98, height: 72).contentShape(.rect(cornerRadius: 24))
                            }
                            .glass(in: .rect(cornerRadius: 24), interactive: true)
                            .accessibilityLabel(player.isPlaying ? tr("Pause") : tr("Play"))
                            skip(5, icon: "goforward.5", label: tr("Forward 5 seconds"))
                        }
                    }
                    .environment(\.layoutDirection, .leftToRight)
                    Menu {
                        Toggle("Follow transcript", isOn: $follow)
                        Button("Mark this moment", systemImage: "flag") { recording.mark([player.time]) }
                    } label: { Image(systemName: "slider.horizontal.3").font(.title3).frame(maxWidth: .infinity, minHeight: 60).contentShape(.rect) }
                    .accessibilityLabel("Playback options")
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 28).padding(.top, 12).padding(.bottom, 12)
        }
    }

    private func skip(_ seconds: Double, icon: String, label: String) -> some View {
        Button { player.seek(player.time + seconds) } label: {
            Image(systemName: icon).font(.title3.weight(.medium)).frame(width: 60, height: 60).contentShape(.circle)
        }
        .glass(in: .circle, interactive: true)
        .accessibilityLabel(label)
    }
}

/// The recording from start to end, with each spoken section in its speaker's colour.
private struct Timeline: View {
    @Bindable var recording: Recording
    let player: Player

    private var length: Double { max(recording.duration, 0.1) }
    private var speakers: [String] {
        recording.segments.reduce(into: []) { list, segment in if !list.contains(segment.speaker) { list.append(segment.speaker) } }
    }

    var body: some View {
        let order = speakers
        VStack(spacing: 6) {
            GeometryReader { geometry in
                let width = geometry.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(Color(.systemFill)).frame(height: 12)
                    ForEach(Array(recording.segments.enumerated()), id: \.offset) { _, segment in
                        let start = x(segment.start, in: width), end = x(segment.end, in: width)
                        Capsule().fill(SpeakerColor.at(order.firstIndex(of: segment.speaker) ?? 0))
                            .frame(width: max(8, end - start), height: 8).offset(x: start)
                    }
                    ForEach(recording.pins, id: \.self) { mark in Capsule().fill(.purple).frame(width: 3, height: 26).offset(x: x(mark, in: width) - 1.5) }
                    Capsule().fill(.primary).frame(width: 4, height: 34)
                        .offset(x: x(player.time, in: width) - 2)
                        .animation(player.isPlaying ? .linear(duration: 0.1) : nil, value: player.time)
                }
                .frame(height: 44).contentShape(.rect)
                .gesture(DragGesture(minimumDistance: 0).onChanged { player.seek(Double(($0.location.x - 2) / max(width - 4, 1)) * length) })
                .overlay(alignment: .topLeading) {
                    ForEach(recording.pins, id: \.self) { pin in
                        Button { player.seek(pin) } label: { Image(systemName: "flag.fill").font(.caption).frame(width: 24, height: 24).contentShape(.rect) }
                            .buttonStyle(.plain).foregroundStyle(.purple)
                            .contextMenu { Button("Remove mark", systemImage: "flag.slash") { recording.pins.removeAll { $0 == pin } } }
                            .accessibilityLabel("Mark at \(pin.clock)")
                            .offset(x: x(pin, in: width) - 12, y: -18)
                    }
                }
            }
            .frame(height: 44)
            .padding(.top, recording.pins.isEmpty ? 0 : 16)
            .accessibilityElement(children: .contain).accessibilityLabel("Position").accessibilityValue(player.time.clock)
            .accessibilityAdjustableAction { player.seek(player.time + ($0 == .increment ? 5 : -5)) }
            HStack {
                Text(player.time.paddedClock)
                Spacer()
                Text("-\(max(0, length - player.time).paddedClock)")
            }
            .font(.footnote).monospacedDigit().foregroundStyle(.secondary).padding(.horizontal, 4)
        }
    }

    private func x(_ time: Double, in width: CGFloat) -> CGFloat { 2 + CGFloat(min(max(time / length, 0), 1)) * (width - 4) }
}

enum SpeakerColor {
    /// Light and dark variants, so every colour stands out from the track in both themes.
    private static let palette: [(light: UInt32, dark: UInt32)] = [
        (0x7FA32B, 0xD5F29A), (0xA855C7, 0xCB87E3), (0x2E8FB8, 0x8AD4F2), (0xD07A22, 0xF7BE82), (0xC94F6D, 0xF59AB0),
    ]

    static func at(_ index: Int) -> Color {
        let pair = palette[index % palette.count]
        return Color(UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? pair.dark : pair.light
            return UIColor(red: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
        })
    }
}
