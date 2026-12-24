import Foundation
import SwiftData
import Testing
@testable import LocalPlaud

@MainActor struct ChatTests {
    /// The library on the user's iPhone was made before chats were saved.
    @Test func opensALibraryWithoutChats() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = ModelConfiguration(url: folder.appending(path: "Library.store"))
        try autoreleasepool {
            let old = try ModelContainer(for: Recording.self, TaskItem.self, Folder.self, configurations: store)
            let note = Recording(key: "k", title: "Old", date: .now, duration: 5, fileName: "a", source: .recorder, folder: "Work", segments: [Segment(start: 1, end: 2, speaker: "A", text: "Hello")])
            old.mainContext.insert(note)
            note.tasks = [TaskItem(title: "Do it")]
            try old.mainContext.save()
        }
        let new = try ModelContainer(for: Recording.self, TaskItem.self, Folder.self, Chat.self, configurations: store)
        let note = try #require(try new.mainContext.fetch(FetchDescriptor<Recording>()).first)
        #expect(note.title == "Old" && note.segments.count == 1 && note.tasks.count == 1)
        let chat = Chat(title: "Hi")
        chat.turns = [ChatTurn(question: "Hi", answer: "Yes", passages: [.init(note: "k", title: "Old", start: 1, text: "Hello")])]
        chat.files = [ChatFile(name: "a.pdf", content: "text", kind: .pdf)]
        new.mainContext.insert(chat)
        try new.mainContext.save()
        let saved = try #require(try ModelContext(new).fetch(FetchDescriptor<Chat>()).first)
        #expect(saved.turns == chat.turns && saved.files == chat.files && saved.matches("yes") && !saved.matches("no"))
    }

    @Test func finishesAnAnswerAndSurvivesDeleting() async throws {
        let container = try ModelContainer(for: Recording.self, TaskItem.self, Folder.self, Chat.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let note = Recording(key: "k", title: "Budget", date: .now, duration: 5, fileName: "a", source: .recorder, segments: [Segment(start: 3, end: 4, speaker: "A", text: "The budget is fine")])
        context.insert(note)
        let chat = Chat(title: "Budget?"), lost = Chat(title: "Lost")
        context.insert(chat); context.insert(lost)
        chat.turns = [ChatTurn(question: "never answered")]
        ChatWriter.shared.ask("How is the budget?", in: chat, about: [.note(note)], notes: [note])
        ChatWriter.shared.ask("Budget?", in: lost, about: [], notes: [note])
        context.delete(lost); try context.save()
        #expect(chat.turns.map(\.question) == ["How is the budget?"])
        for _ in 0..<300 where chat.turns.last.map(ChatWriter.shared.isWriting) == true { try await Task.sleep(for: .milliseconds(100)) }
        let turn = try #require(chat.turns.last)
        #expect(!turn.isOpen && turn.passages.map(\.text) == ["The budget is fine"] && chat.noteKeys == ["k"])
    }

    @Test func renamesAndRemovesFolders() throws {
        let container = try ModelContainer(for: Recording.self, TaskItem.self, Folder.self, Chat.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let note = Recording(key: "k", title: "", date: .now, duration: 5, fileName: "a", source: .recorder, folder: "Work")
        context.insert(note)
        Folder.ensure(["Work", "Home"], in: context)
        func folders() -> [Folder] { (try? context.fetch(FetchDescriptor<Folder>(sortBy: [SortDescriptor(\.name)]))) ?? [] }
        try #require(folders().last).rename(to: "Office", in: context)
        #expect(note.folder == "Office" && folders().map(\.name) == ["Home", "Office"])
        try #require(folders().last).rename(to: "Home", in: context)
        #expect(note.folder == "Home" && folders().map(\.name) == ["Home"])
        try #require(folders().first).remove(from: context)
        #expect(note.folder == nil && folders().isEmpty)
    }
}
