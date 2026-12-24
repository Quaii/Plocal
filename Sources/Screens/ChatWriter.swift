import Foundation
import Observation
import SwiftData

/// Writes answers into chats. An answer is finished even when the user has left the page.
@MainActor @Observable
final class ChatWriter {
    static let shared = ChatWriter()
    /// What is done for an answer, one after the other.
    enum Step: Equatable {
        case searching, reading(passages: Int), readingNotes(Int), thinking, writing
        var label: String {
            switch self {
            case .searching: tr("Searching your notes")
            case .reading(let count): count == 1 ? tr("Reading 1 passage") : tr("Reading \(count) passages")
            case .readingNotes(let count): count == 1 ? tr("Reading the note") : tr("Reading \(count) notes")
            case .thinking: tr("Thinking")
            case .writing: tr("Writing")
            }
        }
    }

    /// The work on an open question.
    struct Work { let began: Date; var steps: [Step]; var text = "" }

    private var running: [UUID: Work] = [:]
    /// How the answers written since the app was opened went.
    private var ended: [UUID: (seconds: Double, failed: Bool)] = [:]

    func isWriting(_ turn: ChatTurn) -> Bool { running[turn.id] != nil }
    func work(on turn: ChatTurn) -> Work? { running[turn.id] }
    func ending(of turn: ChatTurn) -> (seconds: Double, failed: Bool)? { ended[turn.id] }

    func ask(_ question: String, in chat: Chat, about attachments: [Attachment], notes: [Recording]) {
        let chosen = attachments.compactMap { if case let .note(note) = $0 { note } else { nil } }
        let previous = chat.turns.compactMap { turn in turn.answer.map { (turn.question, $0) } }
        let turn = ChatTurn(question: question), id = turn.id
        chat.noteKeys = chosen.map(\.key)
        chat.files = attachments.compactMap(\.file)
        // A question that never got its answer is replaced by asking again.
        chat.turns = chat.turns.filter { !$0.isOpen || running[$0.id] != nil } + [turn]
        chat.changedAt = .now
        try? chat.modelContext?.save()
        ModelCatalog.shared.refresh()
        let began = Date.now, model = ModelCatalog.shared.current
        running[id] = Work(began: began, steps: [.searching])
        Task {
            // Lets the page show the question before the search takes its time.
            await Task.yield()
            let hits = Assistant.search(question, in: chosen.isEmpty ? notes : chosen)
            if !chosen.isEmpty { running[id]?.steps.append(.readingNotes(chosen.count)) }
            else if !hits.isEmpty { running[id]?.steps.append(.reading(passages: hits.count)) }
            else if !notes.isEmpty { running[id]?.steps.append(.readingNotes(notes.count)) }
            var done = turn
            done.passages = hits.map { .init(note: $0.recording.key, title: $0.recording.title, start: $0.segment.start, text: $0.segment.text) }
            if model.canAnswer {
                running[id]?.steps.append(.thinking)
                do {
                    done.answer = try await Assistant.answer(question, notes: notes, attachments: attachments, hits: hits, previous: previous, using: model) { text in
                        if self.running[id]?.text.isEmpty == true { self.running[id]?.steps.append(.writing) }
                        self.running[id]?.text = text
                    }
                    ended[id] = (Date.now.timeIntervalSince(began), false)
                } catch {
                    ended[id] = (Date.now.timeIntervalSince(began), true)
                    done.remark = hits.isEmpty ? tr("The answer couldn't be written. \(error.localizedDescription)") : tr("The answer couldn't be written. These passages match:")
                }
            } else { done.remark = Assistant.help + " " + (hits.isEmpty ? tr("No passage matches your question.") : tr("Until then, these passages match:")) }
            running[id] = nil
            // The chat may have been deleted in the meantime.
            guard chat.modelContext != nil, !chat.isDeleted else { return }
            chat.turns = chat.turns.map { $0.id == id ? done : $0 }
            try? chat.modelContext?.save()
        }
    }
}

extension Attachment {
    var file: ChatFile? {
        guard case let .text(name, content, icon) = self else { return nil }
        return ChatFile(name: name, content: content, kind: icon == .photo ? .photo : icon == .pdf ? .pdf : .text)
    }

    init(_ file: ChatFile) { self = .text(name: file.name, content: file.content, icon: file.kind == .photo ? .photo : file.kind == .pdf ? .pdf : .txt) }
}
