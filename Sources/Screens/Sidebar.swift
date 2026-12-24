import SwiftData
import SwiftUI

/// Search, and the way to every page.
struct Sidebar: View {
    let isOpen: Bool
    let go: (any Hashable) -> Void
    @Environment(\.modelContext) private var context
    @Environment(Recorder.self) private var recorder
    @Environment(\.accent) private var accent
    @Query(filter: #Predicate<Recording> { !$0.isTrashed }, sort: \Recording.date, order: .reverse) private var notes: [Recording]
    @Query(sort: \Folder.name) private var folders: [Folder]
    @Query(sort: \Chat.changedAt, order: .reverse) private var chats: [Chat]
    @Query(filter: #Predicate<TaskItem> { !$0.done }) private var tasks: [TaskItem]
    @AppStorage("name") private var name = ""
    @AppStorage("role") private var role = ""
    @State private var query = ""
    @State private var edit: FolderEdit?
    @State private var importing = false
    @FocusState private var searching: Bool

    var body: some View {
        VStack(spacing: 0) {
            if !searching { profile }
            search.padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 12)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) { if query.isEmpty { places } else { results } }.padding(.bottom, 20)
            }
            .scrollDismissesKeyboard(.immediately)
            if !searching { bottom }
        }
        .buttonStyle(.plain)
        .onChange(of: isOpen) { if !isOpen { searching = false; query = "" } }
        .folderEditor($edit)
        .importsAudio($importing)
    }

    private var tint: Color { accent ?? .primary }

    private var profile: some View {
        Button { go(SettingsPage.profile) } label: {
            HStack(spacing: 12) {
                ProfilePicture(name: name, size: 40)
                VStack(alignment: .leading, spacing: 1) {
                    Text(name.isEmpty ? tr("Your profile") : name).font(.headline).lineLimit(1)
                    if !role.isEmpty { Text(role).font(.footnote).foregroundStyle(.secondary).lineLimit(1) }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20).padding(.vertical, 6).contentShape(.rect)
        }
        .padding(.top, 4)
    }

    private var search: some View {
        HStack {
            Image(systemName: "magnifyingglass").foregroundStyle(searching ? tint : .secondary)
            TextField("Search notes and chats", text: $query).startsLikeText().autocorrectionDisabled().submitLabel(.search).focused($searching)
            if !query.isEmpty {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }.accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 14).frame(height: 44).background(Color(.tertiarySystemFill), in: .capsule)
    }

    @ViewBuilder private var places: some View {
        row(tr("All notes"), icon: "note.text", count: notes.count) { go(AppPage.notes(folder: nil)) }
        row(tr("Tasks"), icon: "checklist", count: tasks.count { $0.recording?.isTrashed != true }) { go(AppPage.tasks) }
        HStack {
            title("Folders")
            Spacer()
            Menu {
                Button("New folder", systemImage: "folder.badge.plus") { edit = .create }
                Button("Import audio", systemImage: "square.and.arrow.down") { importing = true }
            } label: { Image(systemName: "plus").font(.body.weight(.medium)).foregroundStyle(tint).frame(width: 44, height: 44).contentShape(.rect) }
            .accessibilityLabel("Add").padding(.trailing, 6)
        }
        .padding(.top, 14)
        if folders.isEmpty { Text("No folders yet").font(.subheadline).foregroundStyle(.secondary).padding(.horizontal, 20).padding(.vertical, 8) }
        ForEach(folders) { folder in
            row(folder.name, icon: "folder", count: notes.count { $0.folder == folder.name }) { go(AppPage.notes(folder: folder.name)) }
                .contextMenu {
                    Button("Rename", systemImage: "pencil") { edit = .rename(folder) }
                    Button("Remove folder", systemImage: "trash", role: .destructive) { edit = .remove(folder) }
                }
        }
        if !chats.isEmpty {
            title("Chats").padding(.top, 14)
            ForEach(chats.prefix(6)) { chatRow($0) }
            if chats.count > 6 { row(tr("All chats"), icon: "bubble.left", count: chats.count) { go(AppPage.chats) } }
        }
    }

    @ViewBuilder private var results: some View {
        let found = notes.filter { $0.matches(query) }, said = chats.filter { $0.matches(query) }
        if found.isEmpty, said.isEmpty { Text("Nothing matches “\(query)”.").foregroundStyle(.secondary).padding(.horizontal, 20).padding(.vertical, 8) }
        if !found.isEmpty {
            title("Notes")
            ForEach(found, id: \.key) { note in
                Button { go(note) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(note.title).lineLimit(1)
                        Text(note.date.dayLabel).font(.footnote).foregroundStyle(.secondary).monospacedDigit()
                    }
                    .padding(.horizontal, 20).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
                }
            }
        }
        if !said.isEmpty {
            title("Chats").padding(.top, found.isEmpty ? 0 : 14)
            ForEach(said) { chatRow($0) }
        }
    }

    /// The recorder on the left, as in the pill on Home. Trash and Settings on the right.
    private var bottom: some View {
        VStack(spacing: 4) {
            Divider().padding(.horizontal, 20)
            HStack(spacing: 4) {
                Button { go(SettingsPage.recorder) } label: {
                    HStack(spacing: 7) {
                        HStack(spacing: -1) {
                            if recorder.isConnected { BatteryBar(level: recorder.battery, height: 20) }
                            AppIcon(recorder.model.glyph, size: 24).opacity(recorder.isConnected ? 1 : 0.5)
                        }
                        if recorder.isConnected { BatteryLevel(level: recorder.battery) } else { Text("Off").foregroundStyle(.secondary) }
                    }
                    .font(.subheadline.weight(.medium)).padding(.horizontal, 4).frame(minWidth: 44, minHeight: 48).contentShape(.rect)
                }
                .accessibilityLabel("Recorder").accessibilityValue(recorder.isConnected ? "\(recorder.battery)%" : tr("Not connected"))
                Spacer()
                Button { go(AppPage.trash) } label: { Image(systemName: "trash").font(.title3).foregroundStyle(tint).frame(width: 48, height: 48).contentShape(.rect) }.accessibilityLabel("Trash")
                Button { go(SettingsPage.root) } label: { Image(systemName: "gearshape").font(.title3).foregroundStyle(tint).frame(width: 48, height: 48).contentShape(.rect) }.accessibilityLabel("Settings")
            }
            .padding(.leading, 26).padding(.trailing, 8)
        }
    }

    private func title(_ text: LocalizedStringKey) -> some View {
        Text(text).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).padding(.horizontal, 20).padding(.vertical, 6).accessibilityAddTraits(.isHeader)
    }

    private func row(_ name: String, icon: String, count: Int? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: icon).font(.title3).foregroundStyle(tint).frame(width: 28).accessibilityHidden(true)
                Text(name).lineLimit(1)
                Spacer(minLength: 8)
                if let count, count > 0 {
                    Text("\(count)").font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 20).frame(minHeight: 46).contentShape(.rect)
        }
    }

    private func chatRow(_ chat: Chat) -> some View {
        Button { go(AppPage.ask(.chat(chat.id))) } label: {
            Text(chat.title).lineLimit(1).padding(.horizontal, 20).frame(maxWidth: .infinity, minHeight: 42, alignment: .leading).contentShape(.rect)
        }
        .contextMenu { Button("Delete chat", systemImage: "trash", role: .destructive) { withAnimation(.quick) { context.delete(chat) }; try? context.save() } }
    }
}

/// Every chat, the last one used first.
struct ChatsView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Chat.changedAt, order: .reverse) private var chats: [Chat]

    var body: some View {
        CardList(title: tr("Chats")) {
            if chats.isEmpty { EmptyCard(tr("No chats")) }
            ForEach(chats) { chat in
                VStack(alignment: .leading, spacing: 3) {
                    Text(chat.title).fontWeight(.medium).lineLimit(1)
                    Text(chat.changedAt.dayLabel).font(.footnote).foregroundStyle(.secondary).monospacedDigit()
                }
                .padding(.horizontal, 18).padding(.vertical, 13).cardPiece(first: chat.id == chats.first?.id, last: chat.id == chats.last?.id)
                .background { NavigationLink(value: AppPage.ask(.chat(chat.id))) { EmptyView() }.opacity(0) }
                .swipeActions { Button("Delete", systemImage: "trash", role: .destructive) { context.delete(chat); try? context.save() } }
            }
        }
    }
}
