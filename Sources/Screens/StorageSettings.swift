import SwiftData
import SwiftUI

/// How much room there is on the iPhone and on the recorder, what uses it, and what happens to recordings once they are copied.
struct StorageSettings: View {
    @Environment(Recorder.self) private var recorder
    @Environment(SpeechModels.self) private var models
    @Environment(\.accent) private var accent
    @Query private var everything: [Recording]
    @State private var use: StorageUse?

    var body: some View {
        SettingsForm(Text("Storage")) {
            SettingsSection {
                if let use {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("\(use.free.asSize) free of \(use.total.asSize)").font(.headline)
                        StorageBar(parts: [(accent ?? .plain, use.recordings + use.trash), (Color(.systemGray), use.models), (Color(.systemGray3), use.others)], total: use.total)
                    }
                    .padding(.vertical, 6)
                    row(tr("Recordings"), use.recordings, accent ?? .plain)
                    PageLink { TrashView() } label: { row(tr("Trash"), use.trash, accent ?? .plain) }
                    PageLink { WorkSettings(work: .speech) } label: { row(tr("Speech models"), use.models, Color(.systemGray)) }
                    row(tr("Other apps and system"), use.others, Color(.systemGray3))
                } else { ProgressView().frame(maxWidth: .infinity) }
            } footer: {
                if let use, let hourly = use.perHour { Text("About \(hourly.asSize) per hour of recording. Uncompressed audio you import is made smaller.") }
            }
            SettingsSection {
                if let space = recorder.space {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("\(Int64(space.free).asSize) free of \(Int64(space.total).asSize)").font(.headline)
                        StorageBar(parts: [(accent ?? .plain, Int64(space.total - min(space.free, space.total)))], total: Int64(space.total))
                    }
                    .padding(.vertical, 6)
                } else { Text("Connect the recorder to see its space.").foregroundStyle(.secondary) }
            } header: { Text(recorder.name) } footer: { if let space = recorder.space, !recorder.isConnected { Text("Last read: \(space.readAt.dayLabel)") } }
            AfterCopying()
        }
        .task(id: [everything.count, everything.count { $0.isTrashed }, models.states.values.count { $0 == .ready }]) {
            let files = everything.map { StorageUse.File(url: $0.fileURL, seconds: $0.duration, isTrashed: $0.isTrashed) }
            use = await Task.detached { StorageUse.measure(files) }.value
        }
        .refreshable { await recorder.refresh() }
    }

    private func row(_ title: String, _ bytes: Int64, _ color: Color) -> some View {
        LabeledContent { Text(bytes.asSize).monospacedDigit() } label: {
            HStack(spacing: 10) { Circle().fill(color).frame(width: 9, height: 9).accessibilityHidden(true); Text(title) }
        }
    }
}

/// The choice between keeping a second copy on the recorder and freeing its space.
struct AfterCopying: View {
    @Environment(Recorder.self) private var recorder
    @Query private var everything: [Recording]
    @State private var deleting = false

    var body: some View {
        SettingsSection {
            ChoiceRow(isPicked: !recorder.deletesAfterCopying) { recorder.deletesAfterCopying = false } label: { Text("Keep on both") }
            ChoiceRow(isPicked: recorder.deletesAfterCopying) { recorder.deletesAfterCopying = true } label: { Text("Delete from recorder") }
        } header: { Text("After copying") } footer: {
            Text(recorder.deletesAfterCopying ? tr("Only recordings that arrived complete on this iPhone are deleted from the recorder.") : tr("Each recording is on this iPhone and stays on the recorder too, until you delete it there."))
        }
        let copied = recorder.deletable(everything)
        if recorder.isConnected, !copied.isEmpty {
            SettingsSection {
                Button("Delete copied recordings (\(copied.count))", role: .destructive) { deleting = true }.disabled(recorder.isBusy)
                    .confirmationDialog("Delete copied recordings from the recorder?", isPresented: $deleting, titleVisibility: .visible) {
                        Button("Delete (\(copied.count))", role: .destructive) { Task { await recorder.delete(copied) } }
                    } message: { Text("They stay in this app. The recorder can't bring them back, so the Plaud app can't load them from it anymore either.") }
            }
        }
    }
}

/// What takes up space on this iPhone, in bytes.
struct StorageUse {
    struct File { let url: URL, seconds: Double, isTrashed: Bool }
    var recordings: Int64 = 0, trash: Int64 = 0, models: Int64 = 0, free: Int64 = 0, total: Int64 = 0
    var perHour: Int64?
    var others: Int64 { max(0, total - free - recordings - trash - models) }

    static func measure(_ files: [File]) -> StorageUse {
        var use = StorageUse(), seconds = 0.0
        for file in files {
            let size = size(of: file.url)
            guard size > 0 else { continue }
            seconds += file.seconds
            if file.isTrashed { use.trash += size } else { use.recordings += size }
        }
        // A few minutes say little about an hour.
        if seconds > 600 { use.perHour = Int64(Double(use.recordings + use.trash) / seconds * 3600) }
        for model in SpeechModel.allCases {
            let inside = FileManager.default.enumerator(at: model.folder, includingPropertiesForKeys: [.totalFileAllocatedSizeKey])
            while let url = inside?.nextObject() as? URL { use.models += size(of: url) }
        }
        let room = try? AppFolder.url.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey])
        use.total = Int64(room?.volumeTotalCapacity ?? 0)
        use.free = room?.volumeAvailableCapacityForImportantUsage ?? 0
        return use
    }

    private static func size(of url: URL) -> Int64 { Int64((try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey]))?.totalFileAllocatedSize ?? 0) }
}

private struct StorageBar: View {
    let parts: [(color: Color, bytes: Int64)]
    let total: Int64

    var body: some View {
        GeometryReader { box in
            HStack(spacing: 2) {
                ForEach(parts.indices, id: \.self) { index in
                    let share = CGFloat(parts[index].bytes) / CGFloat(max(total, 1))
                    // A little always shows, so a part that is there never looks empty.
                    if parts[index].bytes > 0 { Rectangle().fill(parts[index].color).frame(width: max(3, share * (box.size.width - 8))) }
                }
                Spacer(minLength: 0)
            }
        }
        .frame(height: 14).background(Color(.systemFill)).clipShape(.capsule).accessibilityHidden(true)
    }
}

extension Int64 {
    var asSize: String { formatted(.byteCount(style: .file, spellsOutZero: false).locale(AppLanguage.current.locale)) }
    /// Whole gigabytes, for places with little room.
    var asRoundSize: String { self < 1_000_000_000 ? asSize : (self / 1_000_000_000 * 1_000_000_000).asSize }
}
