import SwiftUI

/// The bottom of Home: the running recording, and two pages to swipe between. The first is the Ask field, the second records with the iPhone or adds a file.
struct HomeDock: View {
    enum Page: Hashable, CaseIterable { case ask, capture }

    @Binding var showsRecording: Bool
    @Binding var page: Page?
    let ask: (AskStart) -> Void
    let importAudio: () -> Void
    @Environment(Recorder.self) private var recorder
    @Environment(\.accent) private var accent
    @Namespace private var space

    var body: some View {
        VStack(spacing: 8) {
            if let live = recorder.live {
                GlassGroup(spacing: 4) {
                    // The larger panel grows upwards from the pill's place, so nothing on the page moves.
                    Color.clear.frame(height: 48).overlay(alignment: .bottomTrailing) {
                        if showsRecording { RecordingPanel(live: live, space: space) { withAnimation(.move) { showsRecording = false } } }
                        else { RecordingPill(live: live, space: space) { withAnimation(.move) { showsRecording = true } } }
                    }
                }
                .padding(.horizontal, 16)
            }
            PageDots(page: page ?? .ask)
            ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    askField.padding(.horizontal, 16).containerRelativeFrame(.horizontal).id(Page.ask)
                    CaptureBar(importAudio: importAudio).padding(.horizontal, 16).containerRelativeFrame(.horizontal).id(Page.capture)
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging).scrollPosition(id: $page).scrollIndicators(.hidden).scrollClipDisabled()
            .frame(height: 56)
        }
        .padding(.bottom, 4)
        .animation(.move, value: recorder.live == nil)
        .haptic(.impact, trigger: showsRecording).haptic(.selection, trigger: page)
        .onChange(of: recorder.live == nil) { showsRecording = false }
    }

    private var askField: some View {
        Button { ask(.typing) } label: {
            HStack {
                Text("Ask about your notes").foregroundStyle(.secondary)
                Spacer()
                Image(systemName: "sparkles").font(.title3).foregroundStyle(accent ?? .secondary).accessibilityHidden(true)
            }
            .padding(.horizontal, 20).frame(height: 56).contentShape(.capsule)
            .glass(in: .capsule, interactive: true)
        }
        .buttonStyle(.plain)
    }
}

/// Which of the pages is shown, as on the Home Screen.
private struct PageDots: View {
    let page: HomeDock.Page
    @Environment(\.accent) private var accent

    var body: some View {
        HStack(spacing: 7) {
            ForEach(HomeDock.Page.allCases, id: \.self) { one in Circle().fill(one == page ? accent ?? Color.primary.opacity(0.8) : Color.primary.opacity(0.22)).frame(width: 6, height: 6) }
        }
        .animation(.quick, value: page).accessibilityHidden(true)
    }
}

/// Two buttons: record with the iPhone, or add an own recording. While the iPhone records, its time and buttons are here instead.
private struct CaptureBar: View {
    let importAudio: () -> Void
    @Environment(\.accent) private var accent
    private var phone: PhoneRecorder { .shared }

    var body: some View {
        HStack(spacing: 10) {
            if let live = phone.live { running(live).transition(.opacity) } else {
                button(tr("Record"), .mic) { Task { await phone.record() } }.disabled(phone.isSaving).opacity(phone.isSaving ? 0.5 : 1)
                button(tr("Add recording"), .importAudio, action: importAudio)
            }
        }
        .frame(height: 56)
        .animation(.move, value: phone.live == nil)
        .haptic(.impact, trigger: phone.live == nil)
        .alert(phone.problem ?? "", isPresented: Binding(get: { phone.problem != nil }, set: { if !$0 { phone.problem = nil } })) {}
    }

    private func button(_ title: String, _ icon: ImageResource, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(icon).renderingMode(.template).resizable().scaledToFit().frame(width: 22, height: 22).foregroundStyle(accent ?? .primary).accessibilityHidden(true)
                Text(title).fontWeight(.medium).lineLimit(1).minimumScaleFactor(0.7)
            }
            .padding(.horizontal, 14).frame(maxWidth: .infinity).frame(height: 56).contentShape(.capsule)
            .glass(in: .capsule, interactive: true)
        }
        .buttonStyle(.plain)
    }

    private func running(_ live: LiveRecording) -> some View {
        HStack(spacing: 4) {
            Circle().fill(live.tint).frame(width: 8, height: 8).padding(.trailing, 5).accessibilityHidden(true)
            RecordingTime(live: live).font(.title3.weight(.semibold)).monospacedDigit().lineLimit(1).fixedSize()
            Text(verbatim: "iPhone").font(.subheadline).foregroundStyle(.secondary).padding(.leading, 6)
            Spacer(minLength: 8)
            Button { phone.togglePause() } label: { symbol(live.isPaused ? "play.fill" : "pause.fill") }.accessibilityLabel(live.isPaused ? tr("Resume") : tr("Pause"))
            Button { phone.stop() } label: { symbol("stop.fill").foregroundStyle(.red) }.accessibilityLabel("Stop")
        }
        .buttonStyle(.plain)
        .padding(.leading, 20).padding(.trailing, 8).frame(height: 56).glass(in: .capsule)
    }

    private func symbol(_ name: String) -> some View { Image(systemName: name).font(.title3).contentTransition(.symbolEffect(.replace)).frame(width: 46, height: 48).contentShape(.rect) }
}

/// The running recording. Holding it, or tapping the time, opens the larger panel.
private struct RecordingPill: View {
    let live: LiveRecording
    let space: Namespace.ID
    let expand: () -> Void
    @Environment(Recorder.self) private var recorder

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 7) {
                Circle().fill(live.tint).frame(width: 8, height: 8)
                Group { if live.inRange { RecordingTime(live: live).monospacedDigit() } else { Text("Not connected").foregroundStyle(.secondary) } }.font(.subheadline.weight(.medium))
                MarkCount(live: live).font(.subheadline.weight(.medium)).padding(.leading, 2)
            }
            .padding(.leading, 16).padding(.trailing, live.inRange ? 6 : 12).frame(height: 48).contentShape(.rect).onTapGesture(perform: expand)
            .accessibilityElement(children: .combine).accessibilityLabel(live.label).accessibilityAddTraits(.isButton)
            if live.inRange { Group {
                Button { run { await recorder.togglePause() } } label: { icon(live.isPaused ? "play.fill" : "pause.fill") }.accessibilityLabel(live.isPaused ? tr("Resume") : tr("Pause"))
                Button { run { await recorder.stopRecording() } } label: { icon("stop.fill").foregroundStyle(.red) }.accessibilityLabel("Stop")
            }
            .buttonStyle(.plain).disabled(recorder.isBusy) }
        }
        .padding(.trailing, 4).fixedSize()
        .glass(in: .capsule, interactive: true)
        .glassID("recording", in: space)
        .animation(.quick, value: live.marks).haptic(.success, trigger: live.marks?.count ?? 0)
        .simultaneousGesture(LongPressGesture(minimumDuration: 0.35).onEnded { _ in expand() })
    }

    private func icon(_ name: String) -> some View { Image(systemName: name).font(.body).frame(width: 44, height: 48).contentShape(.rect) }

    /// The pill has no room to say what went wrong, so the panel opens then.
    private func run(_ action: @escaping () async -> Void) { Task { await action(); if recorder.error != nil, recorder.live != nil { expand() } } }
}

private extension LiveRecording {
    var tint: Color { !inRange ? .gray : isPaused ? .yellow : .red }
    var label: String { !inRange ? tr("Not connected") : isPaused ? tr("Paused") : tr("Recording") }
}

/// The same as the pill over the full width, a little taller, with a button to mark what is being said.
private struct RecordingPanel: View {
    let live: LiveRecording
    let space: Namespace.ID
    let close: () -> Void
    @Environment(Recorder.self) private var recorder

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button(action: close) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Circle().fill(live.tint).frame(width: 8, height: 8)
                            Text(live.label).foregroundStyle(.secondary)
                            MarkCount(live: live).padding(.leading, 4)
                        }
                        .font(.footnote.weight(.medium))
                        if live.inRange { RecordingTime(live: live).font(.title2.weight(.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
                }
                .accessibilityHint("Makes this smaller")
                if live.inRange { Group {
                    round("flag.fill", tr("Mark this moment"), tint: .purple) { recorder.mark() }
                    Group {
                        round(live.isPaused ? "play.fill" : "pause.fill", live.isPaused ? tr("Resume") : tr("Pause"), tint: .primary) { await recorder.togglePause() }
                        round("stop.fill", tr("Stop"), tint: .red) { await recorder.stopRecording() }
                    }
                    .disabled(recorder.isBusy)
                } }
            }
            if !live.inRange { Text("The connection was lost. The recorder may still be recording.").font(.footnote).foregroundStyle(.secondary) }
            if let error = recorder.error { Text(error).font(.footnote).foregroundStyle(.red) }
        }
        .buttonStyle(.plain)
        .padding(.leading, 20).padding(.trailing, 12).padding(.vertical, 11).frame(maxWidth: .infinity)
        .fixedSize(horizontal: false, vertical: true)
        .glass(in: .rect(cornerRadius: 28))
        .glassID("recording", in: space)
        .animation(.quick, value: live.marks).haptic(.success, trigger: live.marks?.count ?? 0)
    }

    private func round(_ symbol: String, _ label: String, tint: Color, action: @escaping () async -> Void) -> some View {
        Button { Task { await action() } } label: {
            Image(systemName: symbol).font(.title3).foregroundStyle(tint).contentTransition(.symbolEffect(.replace)).frame(width: 48, height: 48).background(Color.primary.opacity(0.08), in: .circle).contentShape(.circle)
        }
        .accessibilityLabel(label)
    }
}
