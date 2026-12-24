import SwiftUI

/// Says who a speaker in a note is, and lets the app learn that voice.
struct SpeakerSheet: View {
    let recording: Recording
    @State var speaker: String
    @Environment(SpeechModels.self) private var models
    @Environment(\.dismiss) private var dismiss
    @AppStorage("learnsVoices") private var learns = true
    @AppStorage("name") private var myName = ""
    @State private var newName = ""
    @State private var working: Voices.Person?
    @State private var problem: String?

    private var typed: String { newName.trimmingCharacters(in: .whitespaces) }
    private var voices: Voices { .shared }

    var body: some View {
        NavigationStack {
            SettingsForm(Text("Who is \(speaker)?")) {
                SettingsSection {
                    row(.me) { ProfilePicture(name: myName, size: 34); VStack(alignment: .leading, spacing: 1) { Text(Voices.myName); if !myName.isEmpty { Text("Me").font(.footnote).foregroundStyle(.secondary) } } }
                    ForEach(voices.others) { voice in row(.known(voice.id)) { VoiceInitials(name: voice.name); Text(voice.name) } }
                    HStack {
                        TextField("Someone else", text: $newName).startsLikeText().submitLabel(.done).onSubmit { if !typed.isEmpty { choose(.new(typed)) } }
                        if working == .new(typed) { ProgressView() } else if !typed.isEmpty { Button("Save") { choose(.new(typed)) }.fontWeight(.semibold).buttonStyle(.borderless) }
                    }
                } footer: { if let problem { Text(problem).foregroundStyle(.orange) } }
                SettingsSection {
                    if models.states[.speakers] == .ready { Toggle("Recognize this voice from now on", isOn: $learns).switchTint() } else { SpeechModelRow(model: .speakers) }
                } footer: { Text("It stays on this iPhone. Ask others before you save their voice.") }
            }
            .disabled(working != nil)
            .toolbar { Button("Done") { dismiss() } }
        }
        .presentationDetents([.medium, .large])
    }

    private func row(_ person: Voices.Person, @ViewBuilder label: () -> some View) -> some View {
        ChoiceRow(isPicked: working != person && speaker == voices.name(of: person)) { choose(person) } label: {
            label()
            if working == person { Spacer(); ProgressView() }
        }
    }

    private func choose(_ person: Voices.Person) {
        let old = speaker, name = voices.name(of: person), before = recording.segments
        problem = nil
        recording.renameSpeaker(old, to: name)
        speaker = name
        guard learns, models.states[.speakers] == .ready else { dismiss(); return }
        working = person
        Task {
            defer { working = nil }
            do {
                // Measured with the lines from before, because the new name may already have lines of its own.
                guard let values = try await VoicePrints.make(from: recording.fileURL, segments: before, speakers: [old])[old] else {
                    problem = tr("The name is changed, but there is too little speech here to learn the voice.")
                    return
                }
                voices.learn(values, of: person, from: recording.key)
                dismiss()
            } catch {
                PlaudLog.write("voice not learned: \(error)")
                problem = tr("The name is changed, but the voice couldn't be learned.")
            }
        }
    }
}

private struct VoiceInitials: View {
    let name: String
    var size: CGFloat = 34
    var body: some View {
        Text(name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined().localizedUppercase).font(.system(size: size * 0.38, weight: .semibold, design: .rounded))
            .frame(width: size, height: size).background(Color.primary.opacity(0.1), in: .circle).accessibilityHidden(true)
    }
}

/// The user's own voice, and the voices of others.
struct VoiceSettings: View {
    @Environment(SpeechModels.self) private var models
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage(Voices.onKey) private var isOn = true
    @AppStorage("name") private var myName = ""
    @State private var microphone: Dictation?
    @State private var started = Date.now
    @State private var isLearning = false
    @State private var isDenied = false
    @State private var problem: String?
    @State private var renaming: Voice?
    @State private var newName = ""
    private var voices: Voices { .shared }

    /// Longer than this isn't needed.
    private static let longest = 20.0, shortest = 8.0

    var body: some View {
        SettingsForm(Text("Voices")) {
            mine.animation(.move, value: microphone != nil).animation(.move, value: isLearning)
            VStack(alignment: .leading, spacing: 9) {
                SectionTitle { Text("Other voices") }.padding(.bottom, 2)
                if voices.others.isEmpty {
                    HStack(spacing: 14) { CardIcon("person.badge.plus"); CardWords(title: Text("No voices yet"), detail: Text("Tap a name in a transcript to add one")) }
                        .padding(18).frame(maxWidth: .infinity, alignment: .leading).cardSurface()
                } else {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: typeSize.isAccessibilitySize ? 1 : 2), spacing: 12) { ForEach(voices.others, content: person) }
                }
            }
            SettingsSection { Toggle(isOn: $isOn) { HStack(spacing: 14) { CardIcon("person.wave.2"); Text("Recognize voices").lineLimit(1).minimumScaleFactor(0.75) } }.switchTint() }
            PageNote(tr("Voices never leave this iPhone."), icon: "lock.fill")
        }
        .onDisappear { microphone?.discard(); microphone = nil }
        .alert("Rename", isPresented: Binding { renaming != nil } set: { if !$0 { renaming = nil } }) {
            TextField("Name", text: $newName)
            Button("Save") { if let renaming, !newName.trimmingCharacters(in: .whitespaces).isEmpty { voices.rename(renaming.id, to: newName) } }
            Button("Cancel", role: .cancel) {}
        }
    }

    // MARK: Your voice

    private var mine: some View {
        VStack(alignment: .leading, spacing: 18) {
            if microphone != nil { speaking } else {
                HStack(spacing: 16) {
                    ProfilePicture(name: myName, size: 68).overlay(alignment: .bottomTrailing) { if voices.me != nil { KnownMark().offset(x: 3, y: 3) } }
                    CardWords(title: Text("Your voice"), detail: Text(state))
                    Spacer(minLength: 0)
                    if voices.me != nil, !isLearning {
                        Menu {
                            if models.states[.speakers] == .ready { Button("Record again", systemImage: "mic") { record() } }
                            Button("Forget my voice", systemImage: "trash", role: .destructive) { if let me = voices.me { voices.remove(me.id) } }
                        } label: { Image(systemName: "ellipsis").font(.headline).foregroundStyle(.secondary).frame(width: 40, height: 40).contentShape(.rect) }
                            .buttonStyle(.plain).accessibilityLabel("Options")
                    }
                }
                switch models.states[.speakers] ?? .absent {
                case .absent: CardAction("\(tr("Download")) · \(SpeechModel.speakers.size(1))") { models.setPaused(false); models.download(.speakers) }
                case .downloading, .preparing: ModelProgress(model: .speakers)
                case .ready: if isLearning { StatusLine(text: tr("Learning your voice")) } else if voices.me == nil { CardAction(tr("Record your voice")) { record() } }
                }
            }
            if let problem = problem ?? (models.states[.speakers] == .absent ? models.error : nil) { Text(problem).font(.footnote).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
            if isDenied { Button("Open the Settings app") { openURL(URL(string: UIApplication.openSettingsURLString)!) }.buttonStyle(.borderless) }
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading).cardSurface()
    }

    private var state: String {
        if voices.me != nil { return tr("Known by its sound") }
        return models.states[.speakers] == .ready ? tr("Read a few lines aloud") : tr("Puts your name into transcripts")
    }

    private var speaking: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Read this aloud:").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            Text("I use this app to keep my conversations. It writes down what everybody says, and it should know when it is me who is talking. That is why I am reading these lines in my normal voice, as if I were sitting at a table with friends.").font(.title3).lineSpacing(5)
            TimelineView(.periodic(from: started, by: 0.2)) { time in
                let passed = time.date.timeIntervalSince(started)
                VStack(spacing: 16) {
                    ProgressView(value: min(max(passed / Self.longest, 0), 1)).tint(.red).accessibilityLabel("Recording")
                    CardAction(tr("Done")) { finish() }.disabled(passed < Self.shortest).opacity(passed < Self.shortest ? 0.35 : 1)
                }
            }
        }
    }

    // MARK: Others

    private func person(_ voice: Voice) -> some View {
        Menu {
            Button("Rename", systemImage: "pencil") { newName = voice.name; renaming = voice }
            Button("Forget", systemImage: "trash", role: .destructive) { voices.remove(voice.id) }
        } label: {
            HStack(spacing: 12) {
                VoiceInitials(name: voice.name, size: 40)
                Text(voice.name).font(.headline).foregroundStyle(Color.primary).lineLimit(1).minimumScaleFactor(0.75)
                Spacer(minLength: 0)
            }
            .padding(14).cardSurface().contentShape(.rect(cornerRadius: 26))
        }
        .buttonStyle(CardButtonStyle())
    }

    private func record() {
        problem = nil; isDenied = false
        let new = Dictation()
        Task {
            do {
                try await new.start()
                started = .now
                microphone = new
                try? await Task.sleep(for: .seconds(Self.longest))
                if microphone === new { finish() }
            } catch Dictation.Failure.denied {
                isDenied = true
                problem = tr("Allow the microphone for Plocal in the Settings app, then try again.")
            } catch Dictation.Failure.recording { problem = tr("Your iPhone is recording. Stop the recording first.") } catch { problem = tr("The microphone couldn't be started.") }
        }
    }

    private func finish() {
        guard let file = microphone?.finish() else { return }
        microphone = nil
        isLearning = true
        Task {
            defer { try? FileManager.default.removeItem(at: file); isLearning = false }
            do {
                guard let values = try await VoicePrints.make(from: file) else { problem = tr("That was too short. Try again."); return }
                voices.learn(values, of: .me, from: Voices.microphone)
            } catch {
                PlaudLog.write("own voice not learned: \(error)")
                problem = tr("Your voice couldn't be learned. Try again.")
            }
        }
    }
}

/// A small tick in the accent color.
private struct KnownMark: View {
    @Environment(\.accent) private var accent
    @Environment(\.accentText) private var accentText
    var body: some View {
        Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(accent == nil ? Color(.systemBackground) : accentText)
            .frame(width: 24, height: 24).background(accent ?? .plain, in: .circle).overlay { Circle().stroke(Color.homeCard, lineWidth: 3) }.accessibilityHidden(true)
    }
}
