import SwiftUI

extension Color {
    /// A warm off-white page behind white cards, or black behind dark grey ones.
    static let homePage = Color(UIColor { $0.userInterfaceStyle == .dark ? .black : UIColor(red: 0.965, green: 0.957, blue: 0.949, alpha: 1) })
    static let homeCard = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 0.11, alpha: 1) : .white })
}

/// Puts each card in whichever column is shorter, so cards of different heights sit close together.
/// A card keeps its column through small changes, so ticking off a task never makes other cards jump across.
/// Once the columns have drifted apart, for example because summaries arrived, all cards are dealt out again.
struct CardColumns: Layout {
    var columns = 2
    var spacing: CGFloat = 12

    struct Cache { var column: [Int] = [], columns = 0 }
    func makeCache(subviews: Subviews) -> Cache { Cache() }
    func updateCache(_ cache: inout Cache, subviews: Subviews) { if cache.column.count != subviews.count { cache = Cache() } }

    private func frames(_ width: CGFloat, _ cards: Subviews, _ cache: inout Cache) -> (frames: [CGRect], height: CGFloat) {
        let each = max(0, (width - spacing * CGFloat(columns - 1)) / CGFloat(columns))
        let heights = cards.map { $0.sizeThatFits(ProposedViewSize(width: each, height: nil)).height }
        let column = Self.deal(heights, columns: columns, spacing: spacing, keeping: cache.columns == columns ? cache.column : [])
        // A width of zero is only a question about the smallest size, and says nothing about real heights.
        if each > 0 { cache = Cache(column: column, columns: columns) }
        var bottoms = Array(repeating: CGFloat(0), count: columns)
        let frames = heights.indices.map { index in
            defer { bottoms[column[index]] += heights[index] + spacing }
            return CGRect(x: CGFloat(column[index]) * (each + spacing), y: bottoms[column[index]], width: each, height: heights[index])
        }
        return (frames, max(0, (bottoms.max() ?? 0) - spacing))
    }

    /// The column of each card. The earlier columns stay as long as they make the page less than about two lines longer.
    static func deal(_ heights: [CGFloat], columns: Int, spacing: CGFloat, keeping earlier: [Int]) -> [Int] {
        var bottoms = Array(repeating: CGFloat(0), count: columns)
        let even = heights.map { height in
            let column = bottoms.indices.min { bottoms[$0] < bottoms[$1] } ?? 0
            bottoms[column] += height + spacing
            return column
        }
        guard earlier.count == heights.count else { return even }
        var old = Array(repeating: CGFloat(0), count: columns)
        for (height, column) in zip(heights, earlier) { old[column] += height + spacing }
        return (old.max() ?? 0) > (bottoms.max() ?? 0) + 48 ? even : earlier
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        let width = proposal.width ?? 360
        return CGSize(width: width, height: frames(width, subviews, &cache).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        for (card, frame) in zip(subviews, frames(bounds.width, subviews, &cache).frames) {
            card.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }
}

/// Cuts tall content at a limit. The second view is the fade, which only gets a height when something is cut.
private struct CutOff: Layout {
    let limit: CGFloat

    private func height(_ width: CGFloat?, _ parts: Subviews) -> CGFloat { parts[0].sizeThatFits(ProposedViewSize(width: width, height: nil)).height }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: proposal.width ?? 170, height: min(height(proposal.width, subviews), limit))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews[0].place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: nil))
        let fade: CGFloat = height(bounds.width, subviews) > limit ? 110 : 0
        subviews[1].place(at: CGPoint(x: bounds.minX, y: bounds.maxY - fade), proposal: ProposedViewSize(width: bounds.width, height: fade))
    }
}

struct HomeCard<Content: View>: View {
    var limit: CGFloat = .infinity
    @ViewBuilder let content: Content

    var body: some View {
        CutOff(limit: limit) {
            VStack(alignment: .leading, spacing: 8) { content }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
            LinearGradient(colors: [.homeCard.opacity(0), .homeCard.opacity(0.95)], startPoint: .top, endPoint: .bottom).allowsHitTesting(false)
        }
        .background(Color.homeCard)
        .clipShape(.rect(cornerRadius: 26))
        .overlay { RoundedRectangle(cornerRadius: 26).strokeBorder(Color.primary.opacity(0.07)) }
        .contentShape(.rect(cornerRadius: 26))
    }
}

/// A note as a small page: its title, then as much of the content as fits. A note that is mostly about things to do shows its tasks.
struct NoteCard: View {
    let recording: Recording
    @Environment(NoteProcessor.self) private var processor

    private var isAboutTasks: Bool { recording.tasks.count >= max(2, recording.points.count) }

    var body: some View {
        HomeCard(limit: 330) {
            Text(recording.title.filled).font(.headline)
            Divider()
            Text(recording.isSample ? tr("Sample, \(recording.date.dayLabel)") : recording.date.dayLabel).font(.footnote).foregroundStyle(.secondary).monospacedDigit()
            if isAboutTasks { ForEach(recording.tasks.sorted { $0.order < $1.order }) { HomeTaskRow(task: $0) } }
            else if let summary = recording.summary { Text(summary.filled) }
            else if let doing = processor.jobs[recording.key]?.label { Text(doing).foregroundStyle(.secondary) }
            else if let first = recording.segments.first { Text(first.text.filled) }
            else { Text("Not transcribed yet, \(recording.duration.clock)").foregroundStyle(.secondary) }
            if !isAboutTasks, !recording.points.isEmpty {
                Text("Key points").fontWeight(.semibold).padding(.top, 2)
                ForEach(recording.points, id: \.self) { point in
                    BulletRow(text: point).padding(.leading, 6)
                }
            }
        }
        .font(.subheadline).multilineTextAlignment(.leading)
    }
}

/// The day and its tasks. Tapping the Tasks line folds them away.
struct DayCard: View {
    let day: Date
    let tasks: [TaskItem]
    let openCount: Int
    @AppStorage("showsHomeTasks") private var showsTasks = true
    @Environment(\.accent) private var accent

    var body: some View {
        HomeCard {
            HStack {
                Text(day.formatted(.inApp.day()).filter(\.isNumber)).font(.system(.largeTitle, weight: .bold)).foregroundStyle(Calendar.current.isDateInToday(day) ? accent ?? .primary : .primary)
                Spacer(minLength: 4)
                VStack(alignment: .trailing, spacing: 1) {
                    Text(day.formatted(.inApp.weekday(.wide))).foregroundStyle(.secondary)
                    // The day itself is already there in large.
                    Text(Calendar.current.isDate(day, equalTo: .now, toGranularity: .year) ? day.formatted(.inApp.month(.wide)) : day.formatted(.inApp.month(.wide).year())).foregroundStyle(.tertiary)
                }
                .font(.footnote.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .accessibilityElement(children: .combine)
            Divider()
            Button { withAnimation(.move) { showsTasks.toggle() } } label: {
                HStack(spacing: 5) {
                    Text("Tasks").fontWeight(.semibold)
                    Text("\(openCount)").foregroundStyle(.secondary).monospacedDigit()
                    Spacer()
                    FoldChevron(isOpen: showsTasks).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                }
                .padding(.vertical, 4).contentShape(.rect)
            }
            .accessibilityLabel("Tasks, \(openCount) to do").accessibilityValue(showsTasks ? tr("Open") : tr("Closed"))
            if showsTasks {
                if tasks.isEmpty { Text("Nothing to do.").foregroundStyle(.secondary) } else {
                    ForEach(tasks) { HomeTaskRow(task: $0) }
                    NavigationLink(value: AppPage.tasks) { Text("All tasks").foregroundStyle(.secondary).padding(.vertical, 4).contentShape(.rect) }
                }
            }
        }
        .font(.subheadline).buttonStyle(.plain)
    }
}

struct HomeTaskRow: View {
    let task: TaskItem
    @Environment(\.accent) private var accent

    var body: some View {
        // Not animated, because an animation would also move the lines of text.
        Button { task.toggle() } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: task.done ? "checkmark.square.fill" : "square").foregroundStyle(task.done ? AnyShapeStyle(accent ?? .plain) : AnyShapeStyle(.tertiary))
                    .contentTransition(.identity)
                Text(task.title.filled).strikethrough(task.done).foregroundStyle(task.done ? .tertiary : .primary).multilineTextAlignment(.leading)
                    // Always as tall as the text needs, and always equally wide, so it breaks into the same lines whether done or not.
                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 3).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityValue(task.done ? tr("Done") : tr("Not done"))
    }
}
