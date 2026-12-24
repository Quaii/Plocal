import Foundation
import SwiftData

/// A question with its answer.
struct ChatTurn: Codable, Identifiable, Hashable {
    /// Keeps the title and text of its own, so an old chat still reads well after the note is gone.
    struct Passage: Codable, Hashable { let note: String, title: String, start: Double, text: String }

    var id = UUID()
    let question: String
    var answer: String?
    var passages: [Passage] = []
    /// Said instead of an answer, or above the passages.
    var remark: String?

    var isOpen: Bool { answer == nil && remark == nil }
}

/// A file the user added to a chat. Only its text is kept.
struct ChatFile: Codable, Hashable {
    enum Kind: String, Codable { case text, pdf, photo }
    let name: String, content: String, kind: Kind
}

@Model
final class Chat {
    @Attribute(.unique) var id: UUID
    var title: String
    var changedAt: Date
    /// The notes it is about. Empty means all of them.
    var noteKeys: [String] = []
    private var turnData = Data()
    private var fileData = Data()

    init(title: String) {
        id = UUID()
        self.title = title
        changedAt = .now
    }

    var turns: [ChatTurn] {
        get { (try? JSONDecoder().decode([ChatTurn].self, from: turnData)) ?? [] }
        set { turnData = (try? JSONEncoder().encode(newValue)) ?? turnData }
    }

    var files: [ChatFile] {
        get { (try? JSONDecoder().decode([ChatFile].self, from: fileData)) ?? [] }
        set { fileData = (try? JSONEncoder().encode(newValue)) ?? fileData }
    }

    func matches(_ query: String) -> Bool {
        title.localizedStandardContains(query) || turns.contains { $0.question.localizedStandardContains(query) || $0.answer?.localizedStandardContains(query) == true }
    }
}
