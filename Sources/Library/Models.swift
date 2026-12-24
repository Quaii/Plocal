import Foundation
import SwiftData
import SwiftUI

struct Segment: Codable, Hashable {
    var start: Double
    var end: Double
    var speaker: String
    var text: String
}

enum RecordingSource: String, Codable {
    case recorder, iphone, imported
    var label: String {
        switch self { case .recorder: tr("Recorder"); case .iphone: "iPhone"; case .imported: tr("Imported") }
    }
    var icon: ImageResource {
        switch self { case .recorder: .waveform; case .iphone: .mic; case .imported: .importAudio }
    }
}

/// One part of a note that its template asked for.
struct NoteSection: Codable, Hashable {
    var title: String
    var items: [String]
}

@Model
final class Recording {
    /// The recorder's own ID, so the same recording is never imported twice.
    @Attribute(.unique) var key: String
    var title: String
    var date: Date
    var duration: Double
    var fileName: String
    var folder: String?
    var sourceRaw: String
    var summary: String?
    var points: [String]
    var segments: [Segment]
    var isSample: Bool
    var isTrashed: Bool = false
    /// Moments marked as important, with the recorder's button or in the app, in seconds.
    var pins: [Double] = []
    var trashedAt: Date?
    /// The title only says when it was recorded, so a written one may replace it.
    var hasPlaceholderTitle: Bool = false
    /// Still needs a transcript or a summary.
    var unfinished: Bool = false
    var tries: Int = 0
    /// The template it was written with. Nil means the default one.
    var templateID: String?
    var sections: [NoteSection] = []
    @Relationship(deleteRule: .cascade, inverse: \TaskItem.recording) var tasks: [TaskItem] = []

    init(key: String, title: String, date: Date, duration: Double, fileName: String, source: RecordingSource,
         folder: String? = nil, summary: String? = nil, points: [String] = [], segments: [Segment] = [], isSample: Bool = false) {
        self.key = key
        self.title = title
        self.date = date
        self.duration = duration
        self.fileName = fileName
        self.sourceRaw = source.rawValue
        self.folder = folder
        self.summary = summary
        self.points = points
        self.segments = segments
        self.isSample = isSample
    }

    var source: RecordingSource { RecordingSource(rawValue: sourceRaw) ?? .imported }
    var fileURL: URL { AudioFiles.folder.appending(path: fileName) }
    var hasWords: Bool { !segments.isEmpty || summary != nil }
    var speakerCount: Int { Set(segments.map(\.speaker)).count }

    func matches(_ query: String) -> Bool {
        query.isEmpty || title.localizedStandardContains(query)
            || (summary?.localizedStandardContains(query) ?? false)
            || segments.contains { $0.text.localizedStandardContains(query) }
    }

    var markdown: String { markdown(withTranscript: true) }

    func markdown(withTranscript: Bool) -> String {
        var out = "# \(title)\n\n\(date.formatted(.inApp.day().month(.wide).year().hour().minute())) · \(duration.clock)\n"
        if let summary { out += "\n## \(tr("Summary"))\n\n\(summary)\n" }
        for section in sections { out += "\n## \(section.title)\n\n" + section.items.map { "- \($0)" }.joined(separator: "\n") + "\n" }
        if sections.isEmpty, !points.isEmpty { out += "\n" + points.map { "- \($0)" }.joined(separator: "\n") + "\n" }
        if !tasks.isEmpty {
            out += "\n## \(tr("Tasks"))\n\n" + tasks.sorted { $0.order < $1.order }.map { "- [\($0.done ? "x" : " ")] \($0.title)" }.joined(separator: "\n") + "\n"
        }
        if withTranscript || summary == nil, !segments.isEmpty {
            out += "\n## \(tr("Transcript"))\n\n" + starredSegments.map { "**\($0.speaker)** (\($0.start.clock)): \($0.text)" }.joined(separator: "\n\n") + "\n"
        }
        return out
    }

    func renameSpeaker(_ old: String, to new: String) {
        segments = segments.map { var segment = $0; if segment.speaker == old { segment.speaker = new }; return segment }
    }

    func mark(_ times: [Double]) {
        let new = times.filter { time in !pins.contains { abs($0 - time) < 0.5 } }
        if !new.isEmpty { pins = (pins + new).sorted() }
    }

    /// The part of the recording each line stands for, up to where the next one starts.
    private static func span(_ segments: [Segment], _ index: Int) -> Range<Double> {
        let from = index == 0 ? 0 : segments[index].start
        return from..<max(from, index + 1 < segments.count ? segments[index + 1].start : .infinity)
    }

    /// Which lines of the transcript have a mark.
    var markedLines: Set<Int> {
        guard !pins.isEmpty else { return [] }
        let segments = segments
        return Set(pins.compactMap { pin in segments.indices.first { Self.span(segments, $0).contains(pin) } })
    }

    func toggleMark(line index: Int) {
        let span = Self.span(segments, index), rest = pins.filter { !span.contains($0) }
        pins = rest.count < pins.count ? rest : (pins + [segments[index].start]).sorted()
    }

    /// The transcript as the note writer gets it, with a star on what was marked.
    var starredSegments: [Segment] {
        let marked = markedLines
        return segments.enumerated().map { index, segment in var line = segment; if marked.contains(index) { line.text = "★ " + line.text }; return line }
    }

    func moveToTrash() { isTrashed = true; trashedAt = .now }
    func restore() { isTrashed = false; trashedAt = nil }
}

@Model
final class Folder {
    @Attribute(.unique) var name: String
    init(name: String) { self.name = name }

    /// Folders used by recordings always exist as folders of their own.
    @MainActor
    static func ensure(_ names: [String], in context: ModelContext) {
        let existing = Set(((try? context.fetch(FetchDescriptor<Folder>())) ?? []).map(\.name))
        for name in Set(names).subtracting(existing) { context.insert(Folder(name: name)) }
        try? context.save()
    }

    /// A folder that already has the new name takes the notes in.
    @MainActor func rename(to new: String, in context: ModelContext) {
        let old = name
        for note in (try? context.fetch(FetchDescriptor<Recording>(predicate: #Predicate { $0.folder == old }))) ?? [] { note.folder = new }
        if (try? context.fetchCount(FetchDescriptor<Folder>(predicate: #Predicate { $0.name == new }))) ?? 0 > 0 { context.delete(self) } else { name = new }
        try? context.save()
    }

    /// Its notes stay, in no folder.
    @MainActor func remove(from context: ModelContext) {
        let old = name
        for note in (try? context.fetch(FetchDescriptor<Recording>(predicate: #Predicate { $0.folder == old }))) ?? [] { note.folder = nil }
        context.delete(self)
        try? context.save()
    }
}

@Model
final class TaskItem {
    var title: String
    var done: Bool
    var doneAt: Date?
    var createdAt: Date?
    var order: Int
    var recording: Recording?

    init(title: String, order: Int = 0, done: Bool = false) {
        self.title = title
        self.order = order
        self.done = done
        createdAt = .now
    }

    /// A task from a note is as old as the note.
    var addedOn: Date { recording?.date ?? createdAt ?? .distantPast }

    /// Ticked-off tasks stay in the lists, crossed out, until the day is over.
    var wasDoneToday: Bool { done && doneAt.map(Calendar.current.isDateInToday) ?? false }

    func toggle() {
        done.toggle()
        doneAt = done ? .now : nil
    }
}

extension Date {
    /// "Today, 9:00", "Yesterday, 14:00" or "18 Dec 2026, 14:00".
    var dayLabel: String {
        let time = formatted(.inApp.hour().minute())
        if Calendar.current.isDateInToday(self) { return tr("Today, \(time)") }
        if Calendar.current.isDateInYesterday(self) { return tr("Yesterday, \(time)") }
        return "\(formatted(.inApp.day().month(.abbreviated).year())), \(time)"
    }
}

extension Double {
    /// Always at least "01:52", so times line up.
    var paddedClock: String {
        let total = Int(self), hours = total / 3600
        let rest = String(format: "%02d:%02d", total / 60 % 60, total % 60)
        return hours > 0 ? "\(hours):\(rest)" : rest
    }

    var clock: String {
        let s = Int(self.rounded(.down))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
}
