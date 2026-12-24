import SwiftData
import SwiftUI

struct HomeView: View {
    @Binding var path: NavigationPath
    let openSidebar: () -> Void
    @Environment(\.modelContext) private var context
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var phase
    @Query(filter: #Predicate<Recording> { !$0.isTrashed }, sort: \Recording.date, order: .reverse) private var recordings: [Recording]
    /// Includes notes in the trash, so they do not count as new on the recorder.
    @Query private var everything: [Recording]
    @Environment(Recorder.self) private var recorder
    @Namespace private var space
    @State private var showRecorder = false
    @State private var showRecording = false
    @State private var dockPage: HomeDock.Page? = .ask
    @State private var importing = false
    @State private var moving: Recording?
    @State private var sharing: Recording?
    @Query private var tasks: [TaskItem]
    /// The day picked in the calendar. Without one, all notes are shown.
    @State private var day: Date? = Calendar.current.startOfDay(for: .now)
    /// The day the calendar was opened on. On a new day it starts again with today.
    @State private var openedOn = Calendar.current.startOfDay(for: .now)
    /// Another one makes the calendar start again with the week around today.
    @State private var calendarID = UUID()
    /// How many of all the notes are there already. More are added when the end of the page comes into sight.
    @State private var reach = 12

    private var openTasks: [TaskItem] {
        tasks.filter { !$0.done && $0.recording?.isTrashed != true }
            .sorted { ($0.addedOn, $1.order) > ($1.addedOn, $0.order) }
    }

    /// The tasks on the card. They are chosen again when Home appears or tasks come and go, but not when one is ticked off, so nothing moves under the finger.
    @State private var chosenTasks: [PersistentIdentifier] = []
    private func chooseTasks() { chosenTasks = newestTasks.map(\.persistentModelID) }

    /// The three newest open tasks, or every task from the picked day. What was ticked off stays in its place, crossed out.
    private var shownTasks: [TaskItem] {
        if let day { return tasks(on: day).sorted { ($0.addedOn, $1.order) > ($1.addedOn, $0.order) } }
        let there = Dictionary(tasks.map { ($0.persistentModelID, $0) }) { one, _ in one }
        return chosenTasks.isEmpty ? newestTasks : chosenTasks.compactMap { there[$0] }.filter { $0.recording?.isTrashed != true }
    }

    private var newestTasks: [TaskItem] {
        let doneToday = tasks.filter { $0.wasDoneToday && $0.recording?.isTrashed != true }.sorted { $0.doneAt ?? .now > $1.doneAt ?? .now }
        return (openTasks.prefix(3) + doneToday.prefix(3)).sorted { ($0.addedOn, $1.order) > ($1.addedOn, $0.order) }
    }

    private func tasks(on day: Date) -> [TaskItem] {
        tasks.filter { $0.recording?.isTrashed != true && Calendar.current.isDate($0.addedOn, inSameDayAs: day) }
    }

    private var shownNotes: [Recording] {
        guard let day else { return Array(recordings.prefix(reach)) }
        return recordings.filter { Calendar.current.isDate($0.date, inSameDayAs: day) }
    }

    private var columns: Int { typeSize.isAccessibilitySize ? 1 : 2 }

    /// The calendar with the notes of the picked day, or all of them.
    private var dayByDay: some View {
        VStack(spacing: 14) {
            HomeCalendar(unfinished: Set(openTasks.map { Calendar.current.startOfDay(for: $0.addedOn) }),
                         notes: Dictionary(grouping: recordings) { Calendar.current.startOfDay(for: $0.date) }, selection: $day) { path.append($0) }
                .id(calendarID)
            CardColumns(columns: columns) {
                DayCard(day: day ?? .now, tasks: shownTasks, openCount: day.map { tasks(on: $0).count { !$0.done } } ?? openTasks.count)
                ForEach(shownNotes, id: \.key, content: card)
                if shownNotes.isEmpty {
                    HomeCard { Text(day == nil ? tr("Recordings appear here once they are copied from your recorder. To record with your iPhone or add a recording, swipe the Ask field aside.") : tr("No notes on this day.")).font(.subheadline).foregroundStyle(.secondary) }
                }
            }
            if day == nil, recordings.count > shownNotes.count {
                // Lazy, so it only appears once it has been scrolled to.
                LazyVStack { ProgressView().frame(height: 44).onAppear { reach += 12 } }.id(reach)
            }
        }
    }

    private func card(_ recording: Recording) -> some View {
        NavigationLink(value: recording) { NoteCard(recording: recording) }.buttonStyle(CardPress())
            .contextMenu {
                Button("Share", systemImage: "square.and.arrow.up") { sharing = recording }
                Button("Move to folder", image: .move) { moving = recording }
                Button("Move to trash", systemImage: "trash", role: .destructive) { withAnimation(.quick) { recording.moveToTrash() }; try? context.save() }
            }
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                dayByDay.padding(.horizontal, 16).padding(.bottom, 24)
            }
            .contentMargins(.top, 8, for: .scrollContent)
            .background(Color.homePage)
            .onChange(of: path.count) { showRecorder = false; showRecording = false; if path.isEmpty { chooseTasks() } }
            .onChange(of: tasks.count { $0.recording?.isTrashed != true }, initial: true) { chooseTasks() }
            .onChange(of: phase) {
                let today = Calendar.current.startOfDay(for: .now)
                // All notes are only shown when asked for, so leaving the app brings the calendar back.
                if today != openedOn && phase == .active || day == nil && phase == .background { openedOn = today; day = today; calendarID = UUID(); reach = 12 }
                if phase == .active { chooseTasks() }
            }
            .overlay {
                // A tap anywhere else closes the open panel.
                if showRecorder || showRecording {
                    Color.clear.contentShape(.rect).onTapGesture { withAnimation(.move) { showRecorder = false; showRecording = false } }
                        .accessibilityHidden(true)
                }
            }
            .pinnedHeader(over: .homePage) {
                let pending = recorder.pending(everything)
                GlassGroup(spacing: 8) {
                    ScreenHeader(title: "Notes") {} trailing: {
                        // Glass ignores opacity, so this leaves the header while the panel is open.
                        if !showRecorder {
                            RecorderPill(expanded: $showRecorder, pending: pending.count, space: space)
                        }
                    }
                    .opacity(showRecorder ? 0 : 1).accessibilityHidden(showRecorder)
                    // The sidebar is opened by swiping, which VoiceOver uses for something else.
                    .accessibilityAction(named: "Menu", openSidebar)
                    // An overlay, so opening the panel never moves the page below it.
                    .overlay(alignment: .top) {
                        if showRecorder {
                            RecorderPanel(pending: pending, space: space) { showRecorder = false; path.append(SettingsPage.recorder) }.fixedSize(horizontal: false, vertical: true)
                                .padding(.top, 8)
                        }
                    }
                }
            }
            .bottomBar(over: .homePage) { HomeDock(showsRecording: $showRecording, page: $dockPage) { path.append(AppPage.ask($0)) } importAudio: { importing = true } }
            // Its date may be long ago, so it wouldn't be among the notes of today.
            .importsAudio($importing, into: nil) { notes in if notes.count == 1 { path.append(notes[0]) } else if notes.count > 1 { path.append(AppPage.notes(folder: nil)) } }
            .withoutNavigationBar()
            .navigationDestination(for: Recording.self) { NoteView(recording: $0) }
            .navigationDestination(for: AppPage.self) { page in
                switch page {
                case .tasks: TasksView()
                case .trash: TrashView()
                case .chats: ChatsView()
                case .notes(let folder): NotesView(folder: folder)
                case .ask(let start): AskView(start: start)
                }
            }
            .navigationDestination(for: SettingsPage.self) { SettingsDestination(page: $0) }
        }
        .sheet(item: $moving) { MoveSheet(recordings: [$0]) }
        .sheet(item: $sharing) { ShareNote(recording: $0) }
    }
}

/// The recorder's status: a pill in the header that grows to the full width when tapped.
struct RecorderPill: View {
    @Binding var expanded: Bool
    let pending: Int
    let space: Namespace.ID
    @Environment(Recorder.self) private var recorder
    @Environment(\.accent) private var accent

    var body: some View {
        Button { withAnimation(.move) { expanded = true } } label: {
            HStack(spacing: 7) {
                HStack(spacing: -1) { // The icon has empty space at its sides.
                    if recorder.isConnected { BatteryBar(level: recorder.battery, height: 17) }
                    AppIcon(recorder.model.glyph, size: 20).opacity(recorder.state == .disconnected ? 0.5 : 1)
                }
                if recorder.isSyncing { ProgressView().controlSize(.small) }
                else if recorder.state == .disconnected { Text("Off") }
                else if recorder.state == .connecting { ProgressView().controlSize(.small) }
                else { BatteryLevel(level: recorder.battery) }
                if pending > 0, recorder.state == .connected, recorder.live == nil { Circle().fill(accent ?? .plain).frame(width: 7, height: 7) }
                Image(systemName: "chevron.down").font(.caption2.weight(.bold)).foregroundStyle(.secondary)
            }
            .font(.subheadline.weight(.medium))
            .lineLimit(1).fixedSize()
            .padding(.horizontal, 14).frame(height: 44).contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .glass(in: .capsule, interactive: true)
        .glassID("recorder", in: space)
        .accessibilityLabel("Recorder")
        .accessibilityValue(recorder.state == .connecting ? tr("Connecting") : recorder.state == .disconnected ? tr("Not connected") : tr("\(recorder.battery)%, \(pending) new"))
    }
}

struct RecorderPanel: View {
    let pending: [RecorderFile]
    let space: Namespace.ID
    let openSettings: () -> Void
    @Environment(Recorder.self) private var recorder
    @State private var adding = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Button(action: openSettings) {
                HStack(spacing: 12) {
                    HStack(spacing: -1) {
                        if recorder.isConnected { BatteryBar(level: recorder.battery, height: 24) }
                        AppIcon(recorder.model.glyph, size: 28)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(recorder.name).font(.headline)
                        Text(recorder.state == .connecting ? recorder.status : recorder.isConnected ? tr("\(recorder.files.count) recordings") : tr("Not connected"))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if recorder.isConnected { BatteryLevel(level: recorder.battery).font(.headline) }
                    Image(systemName: "chevron.forward").font(.caption.weight(.bold)).foregroundStyle(.secondary)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain).accessibilityHint("Opens the recorder settings")
            if case let .syncing(done, total, progress) = recorder.state {
                ProgressView(value: progress) {
                    HStack {
                        Text(recorder.fast == .opening ? tr("Switching on the recorder's Wi-Fi") : recorder.fast.map { $0 != .copying } ?? false ? tr("Waiting for the Wi-Fi") : recorder.fast == nil ? tr("Copying \(done + 1) of \(total)") : tr("Copying \(done + 1) of \(total) over Wi-Fi")).monospacedDigit()
                        Spacer()
                        if recorder.fast == nil, recorder.info?.hasWiFi == true, recorder.live == nil { Button("Use Wi-Fi") { Task { await recorder.syncFast() } }.buttonStyle(.plain).padding(.trailing, 8) }
                        Button("Stop") { recorder.stopSync() }.buttonStyle(.plain).foregroundStyle(.secondary)
                    }
                    .font(.subheadline)
                }
            }
            if recorder.hasRival { Text(Recorder.rivalAdvice).font(.footnote).foregroundStyle(.orange) }
            if let error = recorder.error, error != Recorder.rivalAdvice { Text(error).font(.footnote).foregroundStyle(.red) }
            HStack {
                Button { adding = true } label: { HStack(spacing: 6) { AppIcon(.add, size: 18); Text("Add device") } }
                Spacer()
                if recorder.state == .disconnected {
                    Button("Connect") { recorder.connect() }
                } else if !pending.isEmpty, !recorder.isSyncing {
                    if recorder.info?.hasWiFi == true, recorder.live == nil { Button("Use Wi-Fi") { Task { await recorder.syncFast() } }.foregroundStyle(.secondary).padding(.trailing, 8) }
                    Button("Sync \(pending.count) new") { Task { await recorder.sync(pending) } }
                }
            }
            .buttonStyle(.plain).font(.subheadline.weight(.medium))
        }
        .padding(18)
        .glass(in: .rect(cornerRadius: 28))
        .glassID("recorder", in: space)
        .padding(.horizontal, 20)
        .sheet(isPresented: $adding) { AddDeviceSheet() }
    }
}

struct AddDeviceSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(Recorder.self) private var recorder

    @ViewBuilder private var connection: some View {
        if let error = recorder.error { Text(error).foregroundStyle(.red) }
        if recorder.state == .connecting { ProgressView(recorder.status).frame(maxWidth: .infinity) }
        else if recorder.isConnected { Text("\(recorder.name) is connected.").frame(maxWidth: .infinity) }
        else {
            Button { dismiss(); recorder.connect() } label: { Text("Connect").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 8) }.glassButton(prominent: true).onAccent()
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text(Recorder.isDemo ? tr("The simulator has no Bluetooth. This only changes the pictures.") : tr("Turn the recorder on, keep it nearby and close the Plaud app.")).foregroundStyle(.secondary)
                    RecorderCarousel().frame(height: 380).padding(.horizontal, -20)
                    if !Recorder.isDemo { connection }
                }
                .padding(20)
            }
            .background(Color.homePage)
            .navigationTitle("Add device")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
        .presentationDetents([.large])
    }
}

struct RecordingRow: View {
    let recording: Recording

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(recording.title).font(.body.weight(.medium)).lineLimit(1)
                if recording.isSample {
                    Text("Sample").font(.caption2).padding(.horizontal, 6).padding(.vertical, 2).background(.quaternary, in: .capsule)
                }
            }
            Text(verbatim: "\(recording.date.formatted(.inApp.day().month(.abbreviated).year().hour().minute())), \(recording.duration.clock)")
                .font(.footnote).foregroundStyle(.secondary).monospacedDigit()
            Text(recording.summary ?? tr("Not transcribed yet")).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
    }
}

/// Notes of one month that follow each other in a list.
struct NoteGroup: Identifiable {
    let id: String
    var notes: [Recording]

    static func months(_ notes: [Recording]) -> [NoteGroup] {
        notes.reduce(into: []) { groups, note in
            if let last = groups.last?.notes.last, Calendar.current.isDate(last.date, equalTo: note.date, toGranularity: .month) { groups[groups.count - 1].notes.append(note) }
            else { groups.append(NoteGroup(id: note.date.formatted(.inApp.month(.wide).year()), notes: [note])) }
        }
    }
}
