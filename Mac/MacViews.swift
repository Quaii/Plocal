import SwiftData
import SwiftUI
import UniformTypeIdentifiers

enum MacPage: Hashable { case notes, tasks, ask, trash, folder(String) }

struct MacRootView: View {
    @Environment(Desk.self) private var desk
    @Query(sort: \Recording.date, order: .reverse) private var recordings: [Recording]
    @Query(sort: \Folder.name) private var folders: [Folder]
    @State private var page: MacPage? = .notes
    @State private var selected: Recording?
    @State private var search = ""
    @State private var importing = false
    @State private var problem: String?

    private var shown: [Recording] {
        recordings.filter { note in
            guard note.isTrashed == (page == .trash), note.matches(search) else { return false }
            if case .folder(let name) = page { return note.folder == name }
            return true
        }
    }

    var body: some View {
        NavigationSplitView {
            List(selection: $page) {
                Label("Notes", systemImage: "waveform").tag(MacPage.notes)
                Label("Tasks", systemImage: "checkmark.circle").tag(MacPage.tasks)
                Label("Ask", systemImage: "text.bubble").tag(MacPage.ask)
                if !folders.isEmpty { Section("Folders") { ForEach(folders) { Label($0.name, systemImage: "folder").tag(MacPage.folder($0.name)) } } }
                Section { Label("Trash", systemImage: "trash").tag(MacPage.trash) }
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 200)
            .safeAreaInset(edge: .bottom) { phone }
        } detail: {
            switch page ?? .notes {
            case .tasks: MacTasksView { selected = $0; page = .notes }
            case .ask: MacAskView(notes: recordings.filter { !$0.isTrashed })
            default: notes
            }
        }
        .dropDestination(for: URL.self) { files, _ in add(files); return !files.isEmpty }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.audio], allowsMultipleSelection: true) { if case .success(let files) = $0 { add(files) } }
        .alert(problem ?? "", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {}
        .onChange(of: page) { if let selected, !shown.contains(selected) { self.selected = nil } }
    }

    private func add(_ files: [URL]) { Task { problem = await desk.add(files) } }

    private var phone: some View {
        SettingsLink {
            HStack(spacing: 8) {
                if desk.server.activity != nil { ProgressView().controlSize(.small) } else { Image(systemName: "iphone") }
                Text(desk.server.activity ?? desk.server.problem ?? (desk.server.isRunning ? tr("Ready for your iPhone") : tr("Starting"))).font(.callout).lineLimit(2)
                Spacer(minLength: 0)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain).foregroundStyle(.secondary).padding(12)
    }

    private var notes: some View {
        HSplitView {
            List(shown, id: \.self, selection: $selected) { MacNoteRow(note: $0) }
                .overlay { if shown.isEmpty { ContentUnavailableView(search.isEmpty ? tr("No notes") : tr("Nothing found"), systemImage: "waveform", description: Text(search.isEmpty && page == .notes ? tr("Drop audio files here, or connect your iPhone in Settings.") : "")) } }
                .frame(minWidth: 240, idealWidth: 300, maxWidth: 420)
            Group {
                if let selected { MacNoteView(note: selected).id(selected.key) } else { ContentUnavailableView("Choose a note", systemImage: "doc.text") }
            }
            .frame(minWidth: 380, maxWidth: .infinity, maxHeight: .infinity)
        }
        .searchable(text: $search)
        .toolbar { Button("Import audio", systemImage: "square.and.arrow.down") { importing = true } }
    }
}

private struct MacNoteRow: View {
    let note: Recording
    @Environment(NoteProcessor.self) private var processor

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(note.title).font(.headline).lineLimit(1)
            Text("\(note.date.dayLabel), \(note.duration.clock)").font(.caption).foregroundStyle(.secondary).monospacedDigit()
            Text(processor.jobs[note.key]?.label ?? note.summary ?? tr("Not transcribed yet")).font(.callout).foregroundStyle(.secondary).lineLimit(2)
        }
        .padding(.vertical, 4)
    }
}

private struct MacNoteView: View {
    @Bindable var note: Recording
    @Environment(NoteProcessor.self) private var processor
    @Environment(\.modelContext) private var context
    @Query(sort: \Folder.name) private var folders: [Folder]
    @State private var player = Player()
    @State private var deleting = false

    private var current: Int? { player.isPlaying || player.time > 0 ? note.segments.lastIndex { $0.start <= player.time + 0.05 } : nil }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 6) {
                    TextField("Title", text: Binding(get: { note.title }, set: { note.title = $0; note.hasPlaceholderTitle = false }), axis: .vertical).textFieldStyle(.plain).font(.title.bold())
                    Text([note.date.dayLabel, note.duration.clock, note.folder].compactMap { $0 }.joined(separator: ", ")).foregroundStyle(.secondary)
                }
                controls
                if let summary = note.summary { section(tr("Summary")) { Text(summary) } } else { section(tr("Summary")) { progress } }
                ForEach(note.sections, id: \.self) { part in section(part.title) { list(part.items) } }
                if note.sections.isEmpty, !note.points.isEmpty { section(tr("Key points")) { list(note.points) } }
                if !note.tasks.isEmpty {
                    section(tr("Tasks")) { ForEach(note.tasks.sorted { $0.order < $1.order }) { MacTaskRow(task: $0) } }
                }
                if !note.segments.isEmpty {
                    section(tr("Transcript")) {
                        LazyVStack(alignment: .leading, spacing: 14) {
                            ForEach(Array(note.segments.enumerated()), id: \.offset) { index, segment in
                                Button { player.seek(segment.start); player.play() } label: {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text("\(segment.speaker)  \(segment.start.clock)").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                                        Text(segment.text).multilineTextAlignment(.leading)
                                    }
                                    .opacity(current == nil || current == index ? 1 : 0.5).contentShape(.rect)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .textSelection(.enabled)
            .frame(maxWidth: 720, alignment: .leading).padding(28).frame(maxWidth: .infinity)
        }
        .toolbar {
            ShareLink(item: note.markdown, preview: SharePreview(note.title))
            Menu("More", systemImage: "ellipsis.circle") {
                if note.summary != nil, !note.segments.isEmpty { Button("Write summary again") { processor.process(note, again: true) } }
                TemplateMenu(recording: note)
                Menu("Move to folder") {
                    Button("No folder") { note.folder = nil }
                    ForEach(folders) { folder in Button(folder.name) { note.folder = folder.name } }
                }
                if note.isTrashed {
                    Button("Restore") { note.restore() }
                    Button("Delete for good", role: .destructive) { deleting = true }
                } else { Button("Move to Trash", role: .destructive) { note.moveToTrash() } }
            }
        }
        .confirmationDialog("Delete this note for good?", isPresented: $deleting) {
            Button("Delete", role: .destructive) { try? FileManager.default.removeItem(at: note.fileURL); context.delete(note); try? context.save() }
        } message: { Text("Its sound on this Mac is deleted too. This can't be undone.") }
        .onAppear { player.load(note.fileURL) }
        .onDisappear { player.pause() }
    }

    @ViewBuilder private var controls: some View {
        if let problem = player.problem {
            Label(problem.title, systemImage: problem == .missing ? "speaker.slash" : problem == .locked ? "lock" : "exclamationmark.triangle")
                .foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
        } else { playback }
    }

    private var playback: some View {
        HStack(spacing: 14) {
            Button(player.isPlaying ? tr("Pause") : tr("Play"), systemImage: player.isPlaying ? "pause.fill" : "play.fill") { player.toggle() }.labelStyle(.iconOnly).controlSize(.large)
            Text(player.time.clock).monospacedDigit().foregroundStyle(.secondary)
            Slider(value: Binding(get: { min(player.time, note.duration) }, set: { player.seek($0) }), in: 0...max(note.duration, 0.1)).accessibilityLabel("Position")
            Text(note.duration.clock).monospacedDigit().foregroundStyle(.secondary)
            Menu("\(player.rate.formatted())x") { ForEach([Float(0.75), 1, 1.25, 1.5, 2], id: \.self) { rate in Button("\(rate.formatted())x") { player.rate = rate } } }.fixedSize()
        }
    }

    @ViewBuilder private var progress: some View {
        switch processor.jobs[note.key] {
        case .waiting: Text("Waiting for other notes").foregroundStyle(.secondary)
        case .transcribing(let stage): StageProgress(stage: stage)
        case .writing: HStack { ProgressView().controlSize(.small); Text("Writing the summary") }
        default:
            if case .failed(let why) = processor.jobs[note.key] { Text(why).foregroundStyle(.secondary) }
            if note.segments.isEmpty, !processor.transcriber.isReady { Text("\(processor.transcriber.help) You find it in Settings.").foregroundStyle(.secondary); SettingsLink() }
            else { Button(note.segments.isEmpty ? tr("Transcribe") : tr("Write summary")) { processor.process(note) } }
        }
    }

    private func list(_ items: [String]) -> some View {
        ForEach(items, id: \.self) { item in BulletRow(text: item) }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) { Text(title).font(.title3.bold()); content() }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct MacTaskRow: View {
    let task: TaskItem

    var body: some View {
        Toggle(isOn: Binding(get: { task.done }, set: { _ in task.toggle() })) { Text(task.title).strikethrough(task.done).foregroundStyle(task.done ? .secondary : .primary) }.toggleStyle(.checkbox)
    }
}

private struct MacTasksView: View {
    @Query private var tasks: [TaskItem]
    @Environment(\.modelContext) private var context
    @State private var new = ""
    let open: (Recording) -> Void

    private var shown: [TaskItem] {
        tasks.filter { $0.recording?.isTrashed != true && (!$0.done || $0.wasDoneToday) }.sorted { ($0.addedOn, $1.order) > ($1.addedOn, $0.order) }
    }

    var body: some View {
        List {
            TextField("New task", text: $new).onSubmit {
                let title = new.trimmingCharacters(in: .whitespaces)
                if !title.isEmpty { context.insert(TaskItem(title: title)); new = "" }
            }
            ForEach(shown) { task in
                HStack {
                    MacTaskRow(task: task)
                    Spacer()
                    if let note = task.recording { Button(note.title) { open(note) }.buttonStyle(.link).lineLimit(1) }
                }
                .padding(.vertical, 4)
            }
        }
        .navigationTitle("Tasks")
    }
}

private struct MacAskView: View {
    let notes: [Recording]
    @State private var turns: [(question: String, answer: String)] = []
    @State private var question = ""
    @State private var asking: String?

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    ForEach(turns.indices, id: \.self) { index in
                        Text(turns[index].question).font(.headline)
                        Text(turns[index].answer)
                    }
                    if let asking { Text(asking).font(.headline); ProgressView().controlSize(.small) }
                }
                .textSelection(.enabled).frame(maxWidth: 720, alignment: .leading).padding(28).frame(maxWidth: .infinity)
            }
            .defaultScrollAnchor(.bottom)
            .overlay { if turns.isEmpty, asking == nil { ContentUnavailableView("Ask about your notes", systemImage: "text.bubble", description: Text(Assistant.canAnswer ? "" : Assistant.help)) } }
            TextField("Ask about your notes", text: $question).textFieldStyle(.roundedBorder).controlSize(.large).onSubmit(ask)
                .disabled(asking != nil || !Assistant.canAnswer).frame(maxWidth: 720).padding(20)
        }
        .navigationTitle("Ask")
    }

    private func ask() {
        let text = question.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        question = ""
        asking = text
        Task {
            do { turns.append((text, try await Assistant.answer(text, notes: notes, attachments: [], hits: Assistant.search(text, in: notes), previous: turns.map { ($0.question, $0.answer) }))) }
            catch { turns.append((text, error.localizedDescription)) }
            asking = nil
        }
    }
}
