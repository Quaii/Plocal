import SwiftData
import SwiftUI
import UniformTypeIdentifiers

enum NoteSort: String, CaseIterable {
    case newest = "Newest first", oldest = "Oldest first", title = "Title", longest = "Longest first"

    var label: LocalizedStringKey { switch self { case .newest: "Newest first"; case .oldest: "Oldest first"; case .title: "Title"; case .longest: "Longest first" } }

    func sort(_ list: [Recording]) -> [Recording] {
        switch self {
        case .newest: list.sorted { $0.date > $1.date }
        case .oldest: list.sorted { $0.date < $1.date }
        case .title: list.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .longest: list.sorted { $0.duration > $1.duration }
        }
    }
}

/// The notes in one folder, or all of them.
struct NotesView: View {
    @State var folder: String?
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(filter: #Predicate<Recording> { !$0.isTrashed }) private var everything: [Recording]
    @Query(sort: \Folder.name) private var folders: [Folder]
    @AppStorage("sort") private var sort = NoteSort.newest
    @State private var selecting = false
    @State private var selection: Set<String> = []
    @State private var moving: [Recording] = []
    @State private var sharing: Recording?
    @State private var showMove = false
    @State private var importing = false
    @State private var edit: FolderEdit?

    @Environment(\.accent) private var accent
    private var notes: [Recording] { sort.sort(everything.filter { folder == nil || $0.folder == folder }) }

    var body: some View {
        CardList(title: folder ?? tr("All notes")) {
            if !folders.isEmpty, !selecting {
                ScrollView(.horizontal, showsIndicators: false) {
                    PillPicker(options: [(nil, tr("All"))] + folders.map { ($0.name, $0.name) }, selection: $folder).padding(.horizontal, 16)
                }
                .padding(.horizontal, -16).padding(.vertical, 4)
            }
            if notes.isEmpty { EmptyCard(tr("No notes")).padding(.top, 10) }
            // By date, the months show where you are.
            if sort == .newest || sort == .oldest {
                ForEach(NoteGroup.months(notes)) { month in
                    CardHeading(month.id)
                    ForEach(month.notes, id: \.key, content: row)
                }
            } else { Color.clear.frame(height: 12); ForEach(notes, id: \.key, content: row) }
        }
        .toolbar { if selecting { Button("Done") { stopSelecting() } } else { Menu("More", image: .more) { menuItems } } }
        .safeAreaInset(edge: .bottom) { if selecting { selectionBar.transition(.rise) } }
        .sheet(item: $sharing) { ShareNote(recording: $0) }
        .sheet(isPresented: $showMove, onDismiss: stopSelecting) { MoveSheet(recordings: moving) }
        .importsAudio($importing, into: folder)
        .folderEditor($edit) { if let new = $0 { folder = new } else { dismiss() } }
    }

    private func row(_ note: Recording) -> some View {
        let isChosen = selection.contains(note.key)
        return Group {
            if selecting {
                Button { withAnimation(.quick) { if isChosen { selection.remove(note.key) } else { selection.insert(note.key) } } } label: {
                    HStack(spacing: 12) {
                        Image(systemName: isChosen ? "checkmark.circle.fill" : "circle").font(.title2).foregroundStyle(isChosen ? AnyShapeStyle(accent ?? .primary) : AnyShapeStyle(.tertiary)).contentTransition(.symbolEffect(.replace))
                        NoteListCard(note: note, showsFolder: folder == nil)
                    }
                }
                .accessibilityAddTraits(isChosen ? .isSelected : [])
            } else {
                // The link is hidden behind the card, because a list would add its own arrow.
                NoteListCard(note: note, showsFolder: folder == nil).background { NavigationLink(value: note) { EmptyView() }.opacity(0).accessibilityHidden(true) }.accessibilityAddTraits(.isButton)
            }
        }
        .buttonStyle(CardPress()).padding(.vertical, 5)
        .swipeActions {
            if !selecting {
                Button("Trash", systemImage: "trash", role: .destructive) { trash([note]) }
                Button("Move", image: .move) { move([note]) }.tint(accent ?? Color(.systemGray))
            }
        }
        .contextMenu {
            Button("Share", systemImage: "square.and.arrow.up") { sharing = note }
            Button("Move to folder", image: .move) { move([note]) }
            Button("Move to trash", systemImage: "trash", role: .destructive) { trash([note]) }
        }
    }

    @ViewBuilder private var menuItems: some View {
        Button("Select", image: .select) { withAnimation(.move) { selecting = true } }.disabled(notes.isEmpty)
        Picker(selection: $sort.animation(.move)) { ForEach(NoteSort.allCases, id: \.self) { Text($0.label) } } label: { Label("Sort by", image: .sort) }.pickerStyle(.menu)
        Button("Import audio", image: .importAudio) { importing = true }
        if let item = folders.first(where: { $0.name == folder }) {
            Button("Rename", image: .rename) { edit = .rename(item) }
            Button("Remove folder", systemImage: "trash", role: .destructive) { edit = .remove(item) }
        }
    }

    private var selectionBar: some View {
        let chosen = notes.filter { selection.contains($0.key) }
        return HStack {
            Button("Move", image: .move) { move(chosen) }
            Spacer()
            Text("\(chosen.count) selected").font(.subheadline).monospacedDigit().contentTransition(.numericText())
            Spacer()
            Button("Trash", systemImage: "trash", role: .destructive) { trash(chosen); stopSelecting() }
        }
        .disabled(chosen.isEmpty)
        .padding(.horizontal, 20).frame(height: 56).glass(in: .capsule).padding(.horizontal, 16).padding(.bottom, 8)
    }

    private func move(_ list: [Recording]) { moving = list; showMove = true }
    private func stopSelecting() { withAnimation(.move) { selecting = false }; selection = [] }
    private func trash(_ list: [Recording]) { withAnimation(.quick) { list.forEach { $0.moveToTrash() } }; try? context.save() }
}

/// A note in the list: its day on the left, then what it is about.
private struct NoteListCard: View {
    let note: Recording, showsFolder: Bool
    @Environment(NoteProcessor.self) private var processor

    private var details: String {
        ([note.date.formatted(.inApp.hour().minute()), note.duration.clock] + (showsFolder ? [note.folder].compactMap(\.self) : [])).joined(separator: " · ")
    }

    var body: some View {
        let open = note.tasks.count { !$0.done }
        HStack(alignment: .top, spacing: 14) {
            VStack(spacing: 0) {
                Text(note.date.formatted(.inApp.weekday(.abbreviated))).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                Text(note.date.formatted(.inApp.day()).filter(\.isNumber)).font(.title2.bold()).monospacedDigit()
            }
            .lineLimit(1).minimumScaleFactor(0.7).frame(width: 38)
            VStack(alignment: .leading, spacing: 4) {
                Text(note.title).font(.headline).lineLimit(1)
                Text(note.summary ?? processor.jobs[note.key]?.label ?? note.segments.first?.text ?? tr("Not transcribed yet")).font(.subheadline).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.leading)
                HStack(spacing: 10) {
                    Text(verbatim: details).monospacedDigit().lineLimit(1)
                    if open > 0 { HStack(spacing: 4) { Image(systemName: "checklist"); Text(verbatim: "\(open)").monospacedDigit() }.accessibilityElement().accessibilityLabel("Tasks, \(open) to do") }
                }
                .font(.footnote).foregroundStyle(.secondary).padding(.top, 2)
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, 12).padding(.trailing, 16).padding(.vertical, 15).cardSurface().contentShape(.rect(cornerRadius: 26))
        .accessibilityElement(children: .combine)
    }
}

/// What is stored on the recorder itself.
struct RecorderFilesView: View {
    @Environment(Recorder.self) private var recorder
    @Query private var everything: [Recording]
    /// Asked about before it is deleted from the recorder.
    @State private var erasing: RecorderFile?

    var body: some View {
        CardList(title: tr("On recorder")) {
            if !recorder.isConnected { EmptyCard(tr("Connect the recorder to see its files.")) }
            else if recorder.files.isEmpty { EmptyCard(tr("The recorder is empty.")) }
            else {
                ForEach(recorder.files) { file in
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(file.date.dayLabel)
                            Text(file.duration.clock).font(.footnote).foregroundStyle(.secondary).monospacedDigit()
                        }
                        Spacer()
                        if recorder.isCopied(file, in: everything) { Text("Copied").font(.subheadline).foregroundStyle(.secondary) }
                        else { Button("Copy") { Task { await recorder.sync([file]) } }.buttonStyle(.bordered).tint(.primary).disabled(recorder.isBusy) }
                    }
                    .padding(.horizontal, 18).padding(.vertical, 13).cardPiece(first: file.id == recorder.files.first?.id, last: file.id == recorder.files.last?.id).contentShape(.rect)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) { Button("Delete", systemImage: "trash") { erasing = file }.tint(.red) }
                    .contextMenu { Button("Delete from recorder", systemImage: "trash", role: .destructive) { erasing = file } }
                }
            }
        }
        .refreshable { await recorder.refresh() }
        .confirmationDialog("Delete this recording from the recorder?", isPresented: Binding(get: { erasing != nil }, set: { if !$0 { erasing = nil } }), titleVisibility: .visible, presenting: erasing) { file in
            Button("Delete", role: .destructive) { Task { await recorder.delete([file]) } }
        } message: { file in
            Text(recorder.deletable(everything).contains(file) ? tr("Your copy in this app stays.") : tr("It hasn't been copied to this iPhone. If you delete it now, it can't be brought back."))
        }
    }
}

enum FolderEdit { case create, rename(Folder), remove(Folder) }

extension View {
    /// Asks for a folder's name, or whether to remove it. `done` gets the new name, or nil once the folder is gone.
    func folderEditor(_ edit: Binding<FolderEdit?>, done: @escaping (String?) -> Void = { _ in }) -> some View { modifier(FolderEditor(edit: edit, done: done)) }
    /// `done` gets the new notes.
    func importsAudio(_ isPresented: Binding<Bool>, into folder: String? = nil, done: @escaping ([Recording]) -> Void = { _ in }) -> some View { modifier(AudioImport(isPresented: isPresented, folder: folder, done: done)) }
}

private struct FolderEditor: ViewModifier {
    @Binding var edit: FolderEdit?
    let done: (String?) -> Void
    @Environment(\.modelContext) private var context
    @State private var name = ""

    private var renaming: Folder? { if case .rename(let folder) = edit { folder } else { nil } }
    private var removing: Folder? { if case .remove(let folder) = edit { folder } else { nil } }
    private var creating: Bool { if case .create = edit { true } else { false } }
    private func shown(_ on: Bool) -> Binding<Bool> { Binding(get: { on }, set: { if !$0 { edit = nil } }) }
    private var clean: String { name.trimmingCharacters(in: .whitespaces) }

    func body(content: Content) -> some View {
        content
            .onChange(of: renaming?.name) { if let old = renaming?.name { name = old } }
            .onChange(of: creating) { if creating { name = "" } }
            .alert("New folder", isPresented: shown(creating)) {
                TextField("Name", text: $name)
                Button("Cancel", role: .cancel) {}
                Button("Create") { if !clean.isEmpty { Folder.ensure([clean], in: context) } }
            }
            .alert("Rename folder", isPresented: shown(renaming != nil), presenting: renaming) { folder in
                TextField("Name", text: $name)
                Button("Cancel", role: .cancel) {}
                Button("Save") { let new = clean; if !new.isEmpty, new != folder.name { folder.rename(to: new, in: context); done(new) } }
            }
            .confirmationDialog("Remove this folder?", isPresented: shown(removing != nil), titleVisibility: .visible, presenting: removing) { folder in
                Button("Remove “\(folder.name)”", role: .destructive) { folder.remove(from: context); done(nil) }
            } message: { _ in Text("Its notes are kept and move out of the folder.") }
    }
}

private struct AudioImport: ViewModifier {
    @Binding var isPresented: Bool
    let folder: String?
    let done: ([Recording]) -> Void
    @Environment(\.modelContext) private var context
    @Environment(NoteProcessor.self) private var processor
    @State private var error: String?

    func body(content: Content) -> some View {
        content
            .picksFiles($isPresented, types: [.audio], several: true) { await add($0) }
            .alert("Import failed", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {} message: { Text(error ?? "") }
    }

    private func add(_ files: [URL]) async {
        var notes: [Recording] = []
        do {
            for url in files {
                let new = try await AudioFiles.importFile(url)
                new.folder = folder
                context.insert(new)
                try context.save()
                processor.added(new)
                notes.append(new)
            }
            done(notes)
        } catch { PlaudLog.write("import: \(error)"); self.error = DiskSpace.explain(error) ?? tr("That file couldn't be read as audio.") }
    }
}

struct MoveSheet: View {
    let recordings: [Recording]
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Folder.name) private var folders: [Folder]
    @State private var newName = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button { move(to: nil) } label: { Label("No folder", image: .library) }
                    ForEach(folders) { item in Button { move(to: item.name) } label: { Label(item.name, image: .folder) } }
                }
                Section { TextField("New folder", text: $newName).startsLikeText().submitLabel(.done).onSubmit { move(to: newName) } }
            }
            .navigationTitle(recordings.count == 1 ? tr("Move note") : tr("Move \(recordings.count) notes"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Cancel") { dismiss() } }
        }
        .presentationDetents([.medium, .large])
    }

    private func move(to name: String?) {
        let clean = name?.trimmingCharacters(in: .whitespaces)
        if name != nil, clean?.isEmpty != false { return }
        if let clean { Folder.ensure([clean], in: context) }
        recordings.forEach { $0.folder = clean }
        try? context.save()
        dismiss()
    }
}

struct TrashView: View {
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<Recording> { $0.isTrashed }, sort: \Recording.trashedAt, order: .reverse) private var trashed: [Recording]
    @State private var deleting: [Recording] = []
    @State private var confirming = false

    var body: some View {
        CardList(title: tr("Trash")) {
            if trashed.isEmpty { EmptyCard(tr("The trash is empty.")) }
            ForEach(trashed, id: \.key) { recording in
                HStack {
                    RecordingRow(recording: recording)
                    Menu {
                        Button("Restore", image: .restore) { recording.restore(); try? context.save() }
                        Button("Delete forever", systemImage: "trash", role: .destructive) { deleting = [recording]; confirming = true }
                    } label: { AppIcon(.more).frame(width: 44, height: 44) }
                    .accessibilityLabel("Options for \(recording.title)")
                }
                .padding(.leading, 18).padding(.trailing, 8).padding(.vertical, 13).cardSurface().padding(.vertical, 5)
            }
        }
        .toolbar { Button("Empty", role: .destructive) { deleting = trashed; confirming = true }.disabled(trashed.isEmpty) }
        .confirmationDialog(deleting.count == 1 ? tr("Delete this note forever?") : tr("Delete \(deleting.count) notes forever?"),
                            isPresented: $confirming, titleVisibility: .visible) {
            Button("Delete forever", role: .destructive) {
                for recording in deleting {
                    try? FileManager.default.removeItem(at: recording.fileURL)
                    if recording.source == .recorder { DeletedNotes.remember(recording.key) }
                    context.delete(recording)
                }
                try? context.save()
            }
        } message: { Text("The audio and transcript are removed from this iPhone. This can't be undone.") }
    }
}
