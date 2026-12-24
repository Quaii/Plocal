import Foundation
import SwiftData
import Testing
@testable import LocalPlaud

struct TranscriptTests {
    private func words(_ text: String, from: Double = 0, step: Double = 0.4) -> [Transcript.Word] {
        text.split(separator: " ").enumerated().map { Transcript.Word(text: String($1), start: from + Double($0) * step, end: from + Double($0 + 1) * step) }
    }

    @Test func splitsBySpeakerAndPause() {
        let all = words("Good morning everyone") + words("Hello there", from: 1.2) + words("Later on", from: 10)
        let lines = Transcript.paragraphs(all, turns: [.init(speaker: "b", start: 0, end: 1.2), .init(speaker: "a", start: 1.2, end: 20)])
        #expect(lines.map(\.text) == ["Good morning everyone", "Hello there", "Later on"])
        #expect(lines.map(\.speaker) == ["Speaker 1", "Speaker 2", "Speaker 2"])
    }

    @Test func partsKeepEveryWord() {
        let lines = (0..<200).map { Segment(start: Double($0), end: Double($0 + 1), speaker: "Speaker 1", text: "Line number \($0) of the talk.") } + [Segment(start: 200, end: 300, speaker: "Speaker 2", text: String(repeating: "long ", count: 500))]
        let parts = Transcript.parts(lines, size: 1_000)
        #expect(parts.allSatisfy { $0.count <= 1_000 })
        #expect((0..<200).allSatisfy { n in parts.contains { $0.contains("Line number \(n) of") } })
        #expect(parts.joined().components(separatedBy: "long").count == 501)
    }
}

struct ProviderTests {
    @Test func readsTimedAndPlainReplies() throws {
        let timed = try Account.openWords( Data(#"{"text":"Hi. Bye.","segments":[{"id":0,"start":0,"end":1.5,"text":" Hi."},{"id":1,"start":1.5,"end":3,"text":" Bye."}]}"#.utf8), start: 0, duration: 3)
        #expect(timed.map(\.start) == [0, 1.5])
        #expect(try Account.openWords( Data(#"{"text":"Hi."}"#.utf8), start: 0, duration: 3).first?.end == 3)
    }

    @Test @MainActor func readsNotesInsideOtherText() throws {
        let draft = NoteWriter.clean(try NoteWriter.parse("```json\n{\"title\":\"\\\"Budget.\\\"\",\"summary\":\" S \",\"points\":[\"- One\",\"one\"],\"tasks\":[]}\n```"))
        #expect(draft == NoteDraft(title: "Budget", summary: "S", points: ["One"], tasks: []))
        #expect(throws: (any Error).self) { try NoteWriter.parse("sorry") }
    }
}

/// These use Apple's language model, so they only run where Apple Intelligence is on.
@MainActor @Suite(.serialized, .enabled(if: Assistant.isAvailable))
struct WritingTests {
    private let talk = ["Speaker 1: Hosting went from 400 to 450 euros a month.", "Speaker 2: Then I will list the unused servers by Friday.",
                        "Speaker 1: Good. We won't ask for more budget until that is done."].enumerated().map { index, line in
        let part = line.split(separator: ":", maxSplits: 1)
        return Segment(start: Double(index * 5), end: Double(index * 5 + 5), speaker: String(part[0]), text: String(part[1]).trimmingCharacters(in: .whitespaces))
    }

    @Test(.timeLimit(.minutes(2))) func finishesANoteThatHasATranscript() async throws {
        UserDefaults.standard.removeObject(forKey: "language")
        let container = try ModelContainer(for: Recording.self, TaskItem.self, Folder.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let note = Recording(key: "t", title: "Recording 1", date: .now, duration: 15, fileName: "none.ogg", source: .recorder, segments: talk)
        note.hasPlaceholderTitle = true
        container.mainContext.insert(note)
        let processor = NoteProcessor(models: SpeechModels())
        processor.process(note)
        while processor.isWorking { try await Task.sleep(for: .milliseconds(100)) }
        #expect(processor.jobs["t"] == nil)
        #expect(!note.unfinished && !note.hasPlaceholderTitle && note.title != "Recording 1")
        #expect(note.summary?.isEmpty == false)
        #expect(note.tasks.contains { $0.title.localizedCaseInsensitiveContains("server") })
        print("WROTE:", note.title, "|", note.summary ?? "", "|", note.points, "|", note.tasks.map(\.title))
    }
}

struct ReminderTests {
    @Test func bringsTasksUpAfterOneThreeAndSevenDays() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Europe/Berlin"))
        func day(_ day: Int, _ hour: Int) throws -> Date { try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))) }
        let plan = Notifications.plan([("Old", try day(10, 12)), ("Late", try day(20, 23)), ("New", try day(22, 8))], now: try day(22, 10), hour: 9, calendar: calendar)
        #expect(plan == [.init(date: try day(23, 9), titles: ["Late", "New"]), .init(date: try day(25, 9), titles: ["New"]),
                         .init(date: try day(27, 9), titles: ["Late"]), .init(date: try day(29, 9), titles: ["New"])])
    }

    @Test @MainActor func tickedOffTasksStayUntilTheDayIsOver() {
        let task = TaskItem(title: "Call Ada")
        task.toggle()
        #expect(task.wasDoneToday)
        task.doneAt = .now.addingTimeInterval(-90_000)
        #expect(!task.wasDoneToday)
        task.toggle()
        #expect(!task.done && !task.wasDoneToday)
    }
}
