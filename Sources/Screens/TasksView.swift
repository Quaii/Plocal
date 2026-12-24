import SwiftData
import SwiftUI

struct TaskRow: View {
    @Bindable var task: TaskItem
    var showsCompletion = false
    @Environment(\.accent) private var accent

    var body: some View {
        Button { withAnimation(.quick) { task.toggle() } } label: {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Image(systemName: task.done ? "checkmark.circle.fill" : "circle").font(.title3).foregroundStyle(task.done ? AnyShapeStyle(accent ?? .primary) : AnyShapeStyle(.tertiary))
                    .contentTransition(.symbolEffect(.replace)).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    // As tall and as wide whether done or not, so ticking never moves the lines.
                    Text(task.title).strikethrough(task.done).foregroundStyle(task.done ? .secondary : .primary).multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).transaction { $0.animation = nil }
                    if showsCompletion, let doneAt = task.doneAt {
                        Text("Completed \(doneAt.dayLabel)").font(.footnote).foregroundStyle(.secondary).monospacedDigit()
                    }
                }
            }
            .padding(.vertical, 5).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .haptic(.selection, trigger: task.done)
        .accessibilityValue(task.done ? tr("Done") : tr("Not done"))
    }
}

/// Open and completed tasks on separate pages. Each group is headed by the note it came from.
struct TasksView: View {
    private struct Group: Identifiable {
        let note: Recording
        let items: [TaskItem]
        var id: String { note.key }
    }

    @Environment(\.modelContext) private var context
    @Query(sort: \TaskItem.order) private var tasks: [TaskItem]
    @Environment(\.accent) private var accent
    @State private var completed = false
    @State private var newTask = ""
    @FocusState private var adding: Bool

    private var live: [TaskItem] { tasks.filter { $0.recording?.isTrashed != true } }

    /// What was ticked off today stays under To do, crossed out, so a wrong tap is easy to undo.
    private var shown: [TaskItem] { live.filter { completed ? $0.done : !$0.done || $0.wasDoneToday } }

    private var groups: [Group] {
        let fromNotes = shown.filter { $0.recording != nil }
        return Dictionary(grouping: fromNotes) { $0.recording?.key ?? "" }.values
            .compactMap { items in items.first?.recording.map { Group(note: $0, items: items) } }
            .sorted { $0.note.date > $1.note.date }
    }

    var body: some View {
        CardList(title: tr("Tasks")) {
            PillPicker(options: [(false, tr("To do (\(live.count { !$0.done }))")), (true, tr("Completed (\(live.count { $0.done }))"))], selection: $completed).padding(.vertical, 4)
            if completed, !live.contains(where: \.done) { EmptyCard(tr("Tasks you tick off show up here.")).padding(.top, 14) }
            if !completed { addField.padding(.top, 14) }
            let own = shown.filter { $0.recording == nil }
            if !own.isEmpty { CardHeading(tr("Added by you")); rows(own, below: false) }
            ForEach(groups) { group in
                source(group.note).padding(.top, 16)
                rows(group.items, below: true)
            }
        }
    }

    private var addField: some View {
        HStack(spacing: 12) {
            Image(systemName: "plus.circle.fill").font(.title3).foregroundStyle(accent ?? .secondary).accessibilityHidden(true)
            TextField("Add a task", text: $newTask).startsLikeText().focused($adding).submitLabel(.done).onSubmit {
                let title = newTask.trimmingCharacters(in: .whitespaces)
                // Ready for the next one, until nothing is typed.
                if !title.isEmpty { withAnimation(.quick) { context.insert(TaskItem(title: title)) }; try? context.save(); adding = true }
                newTask = ""
            }
        }
        .padding(.horizontal, 16).frame(minHeight: 52).cardSurface()
    }

    /// The top of a card: the note its tasks come from.
    private func source(_ note: Recording) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(note.title).font(.headline).lineLimit(1)
                Text(note.folder.map { "\(note.date.dayLabel), \($0)" } ?? note.date.dayLabel).font(.footnote).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(.secondary).accessibilityHidden(true)
        }
        .padding(.horizontal, 18).padding(.top, 15).padding(.bottom, 12).cardPiece(first: true, last: false).contentShape(.rect)
        .background { NavigationLink(value: note) { EmptyView() }.opacity(0) }
        .accessibilityElement(children: .combine).accessibilityHint("Open note")
    }

    private func rows(_ items: [TaskItem], below: Bool) -> some View {
        ForEach(items) { task in
            TaskRow(task: task, showsCompletion: completed).padding(.horizontal, 16).padding(.vertical, 7)
                .cardPiece(first: !below && task.id == items.first?.id, last: task.id == items.last?.id)
                .swipeActions { Button("Delete", systemImage: "trash", role: .destructive) { delete(task) } }
                .contextMenu { Button("Delete", systemImage: "trash", role: .destructive) { delete(task) } }
        }
    }

    private func delete(_ task: TaskItem) { withAnimation(.quick) { context.delete(task) }; try? context.save() }
}
