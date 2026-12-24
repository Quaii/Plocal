import PhotosUI
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

struct AskView: View {
    /// Notes the chat starts with. Empty means all notes.
    var scope: [Recording] = []
    var start = AskStart.idle

    @Environment(\.modelContext) private var context
    @Environment(\.accent) private var accent
    @Query(filter: #Predicate<Recording> { !$0.isTrashed }, sort: \Recording.date, order: .reverse) private var recordings: [Recording]
    @State private var chat: Chat?
    @State private var started = false
    @State private var question = ""
    @State private var attachments: [Attachment] = []
    @State private var suggestions: [String] = []
    @State private var adding = false
    /// The list of models is open.
    @State private var choosing = false
    @State private var pickingNotes = false
    @State private var pickingFile = false
    @State private var pickingPhoto = false
    @State private var photo: PhotosPickerItem?
    @State private var message: String?
    @Environment(NoteProcessor.self) private var processor
    @State private var dictation: Dictation?
    /// Turning speech into text after the microphone is off.
    @State private var hearing = false
    @FocusState private var typing: Bool

    private var turns: [ChatTurn] { chat?.turns ?? [] }
    private var busy: Bool { turns.last.map(ChatWriter.shared.isWriting) ?? false }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    ForEach(turns) { turn in
                        Text(turn.question).padding(.horizontal, 16).padding(.vertical, 11)
                            .background(Color.primary.opacity(0.08), in: .rect(cornerRadius: 22))
                            .padding(.leading, 44).frame(maxWidth: .infinity, alignment: .trailing)
                        reply(turn)
                    }
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(.horizontal, 20).padding(.vertical, 8)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: turns.count) { withAnimation(.move) { proxy.scrollTo("end", anchor: .bottom) } }
            .onChange(of: busy) { withAnimation(.move) { proxy.scrollTo("end", anchor: .bottom) } }
            .onChange(of: suggestions) { if !turns.isEmpty { withAnimation(.move) { proxy.scrollTo("end", anchor: .bottom) } } }
        }
        .overlay { if turns.isEmpty { greeting.allowsHitTesting(false).transition(.opacity) } }
        .animation(.fade, value: turns.isEmpty).animation(.fade, value: busy)
        .overlay {
            if adding || choosing { Color.clear.contentShape(.rect).onTapGesture { withAnimation(.move) { adding = false; choosing = false } }.accessibilityHidden(true) }
        }
        .pinnedHeader(over: .homePage) { Color.clear.frame(height: 0) }.toolbarBackground(.hidden, for: .navigationBar)
        .background(Color.homePage.ignoresSafeArea())
        .bottomBar(over: .homePage) { inputBar }
        .navigationTitle("Ask").navigationBarTitleDisplayMode(.inline)
        .toolbar { if !turns.isEmpty { Button("New chat", systemImage: "square.and.pencil", action: startOver).disabled(busy) } }
        .onDisappear { dictation?.discard(); dictation = nil }
        // Also when coming back from the settings, where a provider may have been added.
        .onAppear { Task { await ModelCatalog.shared.load() } }
        .task {
            guard !started else { return }
            started = true
            await begin()
        }
        .onChange(of: busy) { if !busy, !turns.isEmpty { Task { await suggest() } } }
        .sheet(isPresented: $pickingNotes) { NotePicker(recordings: recordings) { add(.note($0)) } }
        .picksFiles($pickingFile, types: [.audio, .plainText, .pdf]) { if let file = $0.first { await addFile(file) } }
        .photosPicker(isPresented: $pickingPhoto, selection: $photo, matching: .images)
        .onChange(of: photo) { _, item in if let item { photo = nil; Task { await addPhoto(item) } } }
        .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {}
    }

    private func begin() async {
        attachments = scope.map(Attachment.note)
        switch start {
        case .idle: break
        case .typing: typing = true
        case .question(let text): ask(text); return
        case .chat(let id):
            chat = try? context.fetch(FetchDescriptor<Chat>(predicate: #Predicate { $0.id == id })).first
            if let chat { attachments = recordings.filter { chat.noteKeys.contains($0.key) }.map(Attachment.note) + chat.files.map(Attachment.init) }
        }
        if !busy { await suggest() }
    }

    private func startOver() {
        chat = nil
        attachments = scope.map(Attachment.note)
        typing = true
        Task { await suggest() }
    }

    /// Fitting questions and requests: first about the notes, then about where the chat has got to.
    private func suggest() async {
        let count = turns.count
        suggestions = []
        let chosen = attachments.compactMap { if case let .note(note) = $0 { note } else { nil } }
        let earlier = turns.map { ($0.question, $0.answer ?? "") }
        let made = await Assistant.suggestions(for: !chosen.isEmpty ? chosen : scope.isEmpty ? recordings : scope, after: earlier)
        // Another question may have been asked in the meantime.
        if count == turns.count, !busy { withAnimation(.quick) { suggestions = made } }
    }

    private var suggestionList: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(suggestions, id: \.self) { item in
                Button { ask(item) } label: {
                    HStack(spacing: 10) {
                        Text(item).multilineTextAlignment(.leading)
                        Image(systemName: "arrow.up").font(.footnote.weight(.semibold)).foregroundStyle(.secondary).accessibilityHidden(true)
                    }
                    .font(.subheadline.weight(.medium)).padding(.horizontal, 16).padding(.vertical, 12).contentShape(.rect(cornerRadius: 22))
                    .glass(in: .rect(cornerRadius: 22), interactive: true)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
    }

    /// Our own menu, because the system one covers the input bar while it is open.
    private var addPanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            addRow("Notes", icon: .mic) { pickingNotes = true }
            addRow("File", icon: .file) { pickingFile = true }
            addRow("Photo", icon: .photo) { pickingPhoto = true }
        }
        .padding(.vertical, 8).frame(width: 220)
        .glass(in: .rect(cornerRadius: 28))
        .padding(.horizontal, 16)
        .transition(.unfold(from: .bottomLeading))
    }

    private func addRow(_ title: LocalizedStringKey, icon: ImageResource, action: @escaping () -> Void) -> some View {
        Button { withAnimation(.move) { adding = false }; action() } label: {
            HStack(spacing: 12) { AppIcon(icon, size: 24).frame(width: 26); Text(title); Spacer() }
                .padding(.horizontal, 18).frame(height: 46).contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private func reply(_ turn: ChatTurn) -> some View {
        let writer = ChatWriter.shared, work = writer.work(on: turn)
        VStack(alignment: .leading, spacing: 12) {
            // Older chats don't say how long an answer took.
            if let work { StepLine(steps: work.steps, since: work.began).transition(.opacity) }
            else if let end = writer.ending(of: turn) {
                let time = StatusLine.length(max(1, end.seconds))
                StatusLine(text: end.failed ? tr("Failed after \(time)") : tr("Worked for \(time)"), works: false).transition(.opacity)
            }
            if let answer = turn.answer ?? work?.text, !answer.isEmpty { FlowingText(text: Self.styled(answer), isLive: work != nil).lineSpacing(3).reads(like: answer) }
            else if turn.isOpen, work == nil {
                // The app was closed before the answer was finished.
                Text("This question wasn't answered.").foregroundStyle(.secondary)
                Button("Try again") { ask(turn.question) }.buttonStyle(.bordered).tint(.primary)
            }
            if let remark = turn.remark { Text(remark).foregroundStyle(.secondary) }
            if work == nil, !turn.passages.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(turn.passages, id: \.self) { passage in
                        if let note = recordings.first(where: { $0.key == passage.note }) {
                            NavigationLink { TranscriptView(recording: note, startAt: passage.start) } label: { row(passage) }.buttonStyle(.plain)
                        } else { row(passage) }
                        if passage != turn.passages.last { Divider().padding(.leading, 40) }
                    }
                }
                .cardSurface().transition(.opacity)
            }
        }
    }

    /// Models like to write bold words even when they are asked not to.
    private static func styled(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
    }

    /// Fills the page before the first question, and shows what happens with a dictation.
    private var greeting: some View {
        ZStack {
            if dictation != nil { StatusLine(text: tr("Listening")).transition(.swap) }
            else if hearing { StatusLine(text: tr("Transcribing")).transition(.swap) }
            else { Text("What would you like to know?").font(.title2.bold()).lineLimit(1).minimumScaleFactor(0.6).transition(.swap) }
        }
        .animation(.fade, value: dictation == nil).animation(.fade, value: hearing)
        .padding(.horizontal, 24).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func row(_ passage: ChatTurn.Passage) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "waveform").foregroundStyle(.secondary).frame(width: 18).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(passage.title), \(passage.start.clock)").fontWeight(.medium).monospacedDigit().lineLimit(1)
                Text(passage.text).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.leading)
            }
            Spacer(minLength: 0)
        }
        .font(.footnote).padding(.horizontal, 12).padding(.vertical, 11).contentShape(.rect)
    }

    private var inputBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            if adding { addPanel }
            else if choosing { ModelPanel(isTyping: typing) { withAnimation(.move) { choosing = false } }.transition(.unfold(from: .bottomLeading)) }
            // Always right above the field. Inside a chat they make room for the answer while the keyboard is open.
            else if !busy, !suggestions.isEmpty, turns.isEmpty || !typing { suggestionList.transition(.opacity) }
            if !attachments.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(attachments) { item in
                            Button { attachments.removeAll { $0.id == item.id } } label: {
                                HStack(spacing: 6) { AppIcon(item.icon, size: 18); Text(item.name).lineLimit(1); AppIcon(.close, size: 12) }
                                    .font(.footnote.weight(.medium)).padding(.horizontal, 12).padding(.vertical, 8)
                                    .glass(in: .capsule, interactive: true)
                            }
                            .buttonStyle(.plain).accessibilityLabel("Remove \(item.name)")
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
            Group {
                if ModelCatalog.shared.hasProviders {
                    // The question has the full width, and below it is what belongs to it.
                    VStack(alignment: .leading, spacing: 6) {
                        field.padding(.horizontal, 12).padding(.top, 12).frame(minHeight: 40, alignment: .topLeading).contentShape(.rect).onTapGesture { typing = true }
                        HStack(spacing: 4) {
                            addButton
                            ModelPill(isOpen: choosing) { withAnimation(.move) { adding = false; choosing.toggle() } }
                            Spacer(minLength: 4)
                            sendButton
                        }
                    }
                } else {
                    // Without a choice of models, one row is enough. The buttons stay at the bottom when the question gets longer.
                    HStack(alignment: .bottom, spacing: 2) {
                        addButton
                        field.padding(.vertical, 11).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(.rect).onTapGesture { typing = true }
                        sendButton
                    }
                }
            }
            .buttonStyle(.plain).padding(.horizontal, 6).padding(.vertical, 5)
            .glass(in: .rect(cornerRadius: 30)).padding(.horizontal, 16)
        }
        .padding(.bottom, 8)
    }

    private var addButton: some View {
        Button { withAnimation(.move) { choosing = false; adding.toggle() } } label: {
            AppIcon(.add, size: 24).rotationEffect(.degrees(adding ? 45 : 0)).frame(width: 44, height: 44).contentShape(.rect)
        }
        .accessibilityLabel(adding ? tr("Close menu") : tr("Add to chat"))
    }

    private var field: some View {
        TextField(dictation == nil ? tr("Ask about your notes") : tr("Listening"), text: $question, axis: .vertical).startsLikeText().lineLimit(1...4).focused($typing)
            .submitLabel(.send).onSubmit { ask(question) }
    }

    @ViewBuilder private var sendButton: some View {
        if dictation != nil {
            Button { Task { await finishDictation() } } label: { Image(systemName: "stop.circle.fill").font(.title).foregroundStyle(.red).frame(width: 44, height: 44) }.accessibilityLabel("Stop dictation")
        } else if hearing {
            ProgressView().frame(width: 44, height: 44)
        } else if question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            Button { startDictation() } label: { AppIcon(.mic, size: 24).frame(width: 44, height: 44) }.accessibilityLabel("Dictate")
        } else {
            Button { ask(question) } label: { Image(systemName: "arrow.up.circle.fill").font(.title).foregroundStyle(accent ?? .primary).frame(width: 44, height: 44) }
                .disabled(busy).accessibilityLabel("Send")
        }
    }

    private func startDictation() {
        guard processor.transcriber.isReady else { message = tr("Dictation needs a speech model. Download one in Settings, under Transcription."); return }
        guard !processor.isWorking || Place.speech == .api else { message = tr("The speech model is busy with a recording. Try again when it's done."); return }
        let mic = Dictation()
        dictation = mic
        Task {
            do { try await mic.start() } catch {
                dictation = nil
                if case Dictation.Failure.denied = error { message = tr("Allow the microphone for Plocal in the Settings app, then try again.") }
                else if case Dictation.Failure.recording = error { message = tr("Your iPhone is recording. Stop the recording first.") }
                else { message = tr("The microphone didn't start. Another app may be using it.") }
            }
        }
    }

    private func finishDictation() async {
        guard let mic = dictation else { return }
        dictation = nil
        guard let file = mic.finish() else { return }
        hearing = true
        defer { hearing = false; try? FileManager.default.removeItem(at: file) }
        do {
            let text = try await processor.transcriber.dictate(file)
            if text.isEmpty { message = tr("No speech was heard.") } else { question = text; typing = true }
        } catch { message = error.localizedDescription }
    }

    private func add(_ item: Attachment) { if !attachments.contains(where: { $0.id == item.id }) { attachments.append(item) } }

    private func addFile(_ url: URL) async {
        do {
            if UTType(filenameExtension: url.pathExtension)?.conforms(to: .audio) == true {
                let recording = try await AudioFiles.importFile(url)
                context.insert(recording)
                try context.save()
                processor.added(recording)
                add(.note(recording))
            } else { add(.text(name: url.lastPathComponent, content: try Assistant.readText(url), icon: url.pathExtension.lowercased() == "pdf" ? .pdf : .txt)) }
        } catch { message = tr("That file couldn't be read.") }
    }

    private func addPhoto(_ item: PhotosPickerItem) async {
        guard let data = try? await item.loadTransferable(type: Data.self), let text = try? await Assistant.readPhoto(data) else {
            message = tr("That photo couldn't be read.")
            return
        }
        if text.isEmpty { message = tr("No text was found in that photo. Ask can only read text in photos.") }
        else { add(.text(name: tr("Photo \(attachments.count + 1)"), content: text, icon: .photo)) }
    }

    private func ask(_ raw: String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !busy else { return }
        suggestions = []
        question = ""
        typing = false
        let chat = chat ?? Chat(title: text)
        if self.chat == nil { context.insert(chat); self.chat = chat }
        ChatWriter.shared.ask(text, in: chat, about: attachments, notes: recordings)
    }
}

/// Goes through the steps of an answer. Each one stays long enough to be read, also when it was done at once.
struct StepLine: View {
    let steps: [ChatWriter.Step]
    let since: Date
    @State private var shown = 0

    var body: some View {
        StatusLine(text: steps[min(shown, steps.count - 1)].label, since: since)
            .task(id: steps.count) {
                while shown < steps.count - 1 {
                    // Once the answer is there, only that matters.
                    if steps.last == .writing { shown = steps.count - 1; return }
                    try? await Task.sleep(for: .seconds(0.8))
                    if Task.isCancelled { return }
                    shown += 1
                }
            }
    }
}

/// An answer that flows in evenly, however unevenly it arrives. The newest letters fade in.
struct FlowingText: View {
    let text: AttributedString
    let isLive: Bool
    @State private var shown: Double
    /// Kept as state, so the running loop sees every new word.
    @State private var count: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static let edge = 14

    init(text: AttributedString, isLive: Bool) {
        (self.text, self.isLive) = (text, isLive)
        _shown = State(initialValue: isLive ? 0 : .infinity)
        _count = State(initialValue: text.characters.count)
    }

    /// The edge has to pass the last letter too.
    private var isFlowing: Bool { !reduceMotion && shown < Double(count + Self.edge) }

    var body: some View {
        Group {
            if isFlowing { Text(part).accessibilityLabel(Text(text)) } else { Text(text).textSelection(.enabled) }
        }
        .onChange(of: text) { count = text.characters.count }
        .task(id: isLive) {
            // Faster the more is waiting, so it never falls behind.
            while !Task.isCancelled, isLive || isFlowing {
                try? await Task.sleep(for: .milliseconds(33))
                let end = Double(count + (isLive ? 0 : Self.edge)), waiting = end - shown
                if waiting > 0 { shown = min(end, shown + max(1.2, waiting * 0.09)) }
            }
        }
    }

    private var part: AttributedString {
        let end = min(text.characters.count, Int(shown)), solid = max(0, Int(shown) - Self.edge)
        var part = AttributedString(text[..<text.characters.index(text.startIndex, offsetBy: end)])
        for place in solid..<max(solid, end) {
            let from = part.characters.index(part.startIndex, offsetBy: place)
            part[from..<part.characters.index(after: from)].foregroundColor = .primary.opacity(min(1, max(0.05, (shown - Double(place)) / Double(Self.edge))))
        }
        return part
    }
}

struct NotePicker: View {
    let recordings: [Recording]
    let pick: (Recording) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(recordings, id: \.key) { recording in
                Button { pick(recording); dismiss() } label: { RecordingRow(recording: recording) }.buttonStyle(.plain)
            }
            .navigationTitle("Add recording").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Cancel") { dismiss() } }
        }
        .presentationDetents([.medium, .large])
    }
}
