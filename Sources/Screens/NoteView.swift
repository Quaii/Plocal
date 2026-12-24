import SwiftData
import SwiftUI

struct NoteView: View {
    @Bindable var recording: Recording
    @Environment(\.modelContext) private var context
    @Environment(\.accent) private var accent
    @Environment(\.dismiss) private var dismiss
    @Environment(NoteProcessor.self) private var processor
    @Environment(SpeechModels.self) private var models
    @State private var renaming = false
    @State private var moving = false
    @State private var trashing = false
    @State private var sharing = false
    @State private var text = ""
    @State private var isNaming = false
    /// The number of speakers the user picked. The inner nil means the app finds out.
    @State private var recount: Int??
    @State private var player = Player()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                VStack(alignment: .leading, spacing: 12) {
                    Text(recording.title.filled).font(.title.bold()).fixedSize(horizontal: false, vertical: true).reads(like: recording.title)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            Chip(text: recording.date.dayLabel, icon: .calendar)
                            if recording.speakerCount > 0 { Chip(text: recording.speakerCount == 1 ? tr("1 speaker") : tr("\(recording.speakerCount) speakers"), icon: .people) }
                            Chip(text: recording.source.label, icon: recording.source.icon)
                            if let folder = recording.folder { Chip(text: folder, icon: .folder) }
                        }
                    }
                    .scrollClipDisabled()
                }

                NavigationLink { TranscriptView(recording: recording) } label: { audioRow }.buttonStyle(.plain)

                if let summary = recording.summary {
                    section(tr("Summary")) { Text(summary.filled).reads(like: summary) }
                    ForEach(recording.sections, id: \.self) { part in
                        section(part.title) {
                            ForEach(part.items, id: \.self) { item in
                                BulletRow(text: item).reads(like: item)
                            }
                        }
                    }
                    if recording.sections.isEmpty, !recording.points.isEmpty {
                        section(tr("Key points")) {
                            ForEach(recording.points, id: \.self) { point in
                                BulletRow(text: point).reads(like: point)
                            }
                        }
                    }
                } else {
                    section(tr("Summary")) { progress }
                }

                if !recording.pins.isEmpty { section(tr("Marked moments")) { MarkedMoments(recording: recording, player: player) } }

                if !recording.tasks.isEmpty {
                    section(tr("Tasks")) {
                        VStack(spacing: 2) {
                            ForEach(recording.tasks.sorted { $0.order < $1.order }) { TaskRow(task: $0) }
                        }
                    }
                }

                if !recording.segments.isEmpty {
                    VStack(alignment: .leading, spacing: 20) {
                        HStack {
                            Text("Transcript").font(.title2.bold())
                            Spacer()
                            speakerMenu
                        }
                        speakerProgress
                        TranscriptLines(recording: recording, player: player)
                    }
                }
            }
            .padding(20)
        }
        .background(Color(.systemBackground))
        .fadesUnderNavigationBar()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button("Share", systemImage: "square.and.arrow.up") { sharing = true }
            Menu("More", image: .more) {
                Button("Rename", image: .rename) { text = recording.title; renaming = true }
                if recording.summary != nil, !recording.segments.isEmpty { Button("Write summary again", systemImage: "arrow.clockwise") { processor.process(recording, again: true) } }
                TemplateMenu(recording: recording)
                Button("Move to folder", image: .move) { moving = true }
                Button("Move to Trash", systemImage: "trash", role: .destructive) { trashing = true }
            }
        }
        .alert("Rename", isPresented: $renaming) {
            TextField("Title", text: $text)
            Button("Cancel", role: .cancel) {}
            Button("Save") { if !text.trimmingCharacters(in: .whitespaces).isEmpty { recording.title = text; recording.hasPlaceholderTitle = false } }
        }
        .sheet(isPresented: $sharing) { ShareNote(recording: recording) }
        .sheet(isPresented: $moving) { MoveSheet(recordings: [recording]) }
        .onDisappear { player.pause() }
        .bottomBar {
            VStack(spacing: 8) {
                MiniPlayer(recording: recording, player: player)
                NavigationLink { AskView(scope: [recording]) } label: {
                    HStack {
                        Text("Ask about this note").foregroundStyle(.secondary)
                        Spacer()
                        Image(systemName: "sparkles").font(.title3).foregroundStyle(accent ?? .secondary).accessibilityHidden(true)
                    }
                    .padding(.horizontal, 20).frame(height: 56).contentShape(.capsule)
                    .glass(in: .capsule, interactive: true)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16).padding(.bottom, 4)
        }
        .confirmationDialog("Move this note to Trash?", isPresented: $trashing, titleVisibility: .visible) {
            Button("Move to Trash", role: .destructive) { dismiss(); recording.moveToTrash(); try? context.save() }
        } message: { Text("You can restore it from Trash in the menu. Nothing is deleted from the recorder.") }
    }

    private var isWorking: Bool { switch processor.jobs[recording.key] { case .waiting, .transcribing, .writing: true; default: false } }

    /// For when the app has found too many or too few people.
    private var speakerMenu: some View {
        Menu {
            if !Voices.shared.all.isEmpty, recording.segments.contains(where: { Voices.isUnnamed($0.speaker) }), models.states[.speakers] == .ready {
                Button("Recognize voices", systemImage: "person.wave.2") {
                    isNaming = true
                    Task { let named = await Voices.shared.named(recording.segments, in: recording.fileURL, always: true); recording.segments = named; try? context.save(); isNaming = false }
                }
            }
            Section("How many people are speaking?") {
                Button("Automatic") { recount = .some(nil) }
                ForEach(1..<9) { count in Button(count.formatted()) { recount = .some(count) } }
            }
        } label: { Label("Speakers", systemImage: "person.2").font(.subheadline).frame(minHeight: 44).contentShape(.rect) }
        .disabled(isWorking || isNaming)
        .confirmationDialog("Tell the speakers apart again?", isPresented: Binding(get: { recount != nil }, set: { if !$0 { recount = nil } }), titleVisibility: .visible, presenting: recount) { count in
            Button("Transcribe again") { processor.separate(recording, speakers: count) }
        } message: { _ in Text("The recording is transcribed again. Summary and tasks stay, but names you gave to speakers are lost.") }
    }

    @ViewBuilder private var speakerProgress: some View {
        if recording.summary != nil {
            switch processor.jobs[recording.key] {
            case .waiting: Text("Waiting for other notes").foregroundStyle(.secondary)
            case .transcribing(let stage): StageProgress(stage: stage)
            case .failed(let why): Text(why).foregroundStyle(.secondary)
            default: EmptyView()
            }
        }
        if Place.speech == .device, recording.speakerCount == 1, models.states[.separation] != .ready {
            VStack(alignment: .leading, spacing: 10) {
                Text("The model that tells speakers apart isn't on this iPhone, so everything counts as one speaker.").foregroundStyle(.secondary)
                if models.states[.separation] == .absent { Button("Download") { models.download(.separation) }.buttonStyle(.bordered).tint(.primary) } else { ProgressView() }
            }
            .font(.subheadline)
        }
    }

    /// Where the note is on its way to a summary, and what the user can do about it.
    @ViewBuilder private var progress: some View {
        switch processor.jobs[recording.key] {
        case .waiting: Text("Waiting for other notes").foregroundStyle(.secondary)
        case .transcribing(let stage): StageProgress(stage: stage)
        case .writing: StatusLine(text: tr("Writing the summary"), since: processor.writingSince[recording.key])
        default:
            if case .failed(let reason) = processor.jobs[recording.key] { Text(reason).foregroundStyle(.secondary) }
            if recording.segments.isEmpty, !processor.transcriber.isReady, models.usable == nil {
                Text("A speech model turns this recording into text.").foregroundStyle(.secondary)
                NavigationLink("Set up transcription") { WorkSettings(work: .speech) }.buttonStyle(.bordered).tint(.primary)
            } else {
                Button(recording.segments.isEmpty ? tr("Transcribe") : tr("Write summary")) { processor.process(recording) }.buttonStyle(.bordered).tint(.primary)
            }
        }
    }

    private var audioRow: some View {
        HStack(spacing: 14) {
            AppIcon(.waveform, size: 28).frame(width: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text("Audio & transcript").font(.body.weight(.medium))
                Text(recording.duration.clock).font(.footnote).foregroundStyle(.secondary).monospacedDigit()
            }
            Spacer()
            Image(systemName: "chevron.forward").font(.subheadline).foregroundStyle(.tertiary)
        }
        .padding(16)
        .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 18))
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.title2.bold())
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
