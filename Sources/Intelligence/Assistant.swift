import Foundation
import PDFKit
import SwiftUI
@preconcurrency import Vision

/// One passage in a transcript that matches a question.
struct Hit: Identifiable, Hashable {
    var id: String { "\(recording.key)-\(segment.start)" }
    let recording: Recording
    let segment: Segment
    /// The line after the match, because it often holds the answer.
    var next: Segment?
}

enum Attachment: Identifiable {
    case note(Recording)
    case text(name: String, content: String, icon: ImageResource)

    var id: String { switch self { case .note(let r): r.key; case .text(let name, _, _): name } }
    var name: String { switch self { case .note(let r): r.title; case .text(let name, _, _): name } }
    var icon: ImageResource { switch self { case .note: .mic; case .text(_, _, let icon): icon } }
}

/// Answers and suggestions, written by the language model built into iOS, or by one of the user's providers if they chose that.
@MainActor
enum Assistant {
    /// Whether the language model built into iOS can be used. It needs iOS 26 and Apple Intelligence.
    nonisolated static var isAvailable: Bool { if #available(iOS 26, macOS 26, *), !OlderSystem.isImitated { AppleModel.isAvailable } else { false } }
    /// Whether it is a choice at all: only from iOS 26, on devices that can have Apple Intelligence.
    nonisolated static var isOffered: Bool { if #available(iOS 26, macOS 26, *), !OlderSystem.isImitated { AppleModel.isPossible } else { false } }
    /// What to do when nothing can write answers and summaries.
    static var help: String {
        if isOffered { return tr("Turn on Apple Intelligence in the Settings app, or choose a provider under Transcription and AI.") }
        return tr("Choose a provider in Settings, under Transcription and AI.")
    }
    static var canAnswer: Bool { AskModel.standard.canAnswer }
    /// Small enough for the 4,096-token context of iOS 26 with room for the answer. API models read far more.
    private static func budget(_ model: AskModel) -> Int { model.place == .api ? 200_000 : 8_000 }

    /// Questions and requests that fit the notes. Inside a chat, they follow on from the last answer.
    static func suggestions(for notes: [Recording], after chat: [(question: String, answer: String)] = []) async -> [String] {
        // Nothing can be asked about a note without words yet.
        let recent = Array(notes.filter(\.hasWords).sorted { $0.date > $1.date }.prefix(4))
        guard !recent.isEmpty else { return [] }
        let asked = Set(chat.map { $0.question.lowercased() })
        if #available(iOS 26, macOS 26, *), isAvailable {
            let rules = """
            You suggest what a person could ask an assistant about their own recorded notes. \
            Mix questions with things to have written, such as a message to somebody or a list. \
            Each suggestion must be possible with the notes alone. Name the topic. \(NoteWriter.language == NoteLanguage.same ? "Write in the language of the notes." : "Write in \(NoteWriter.language).")
            """
            var prompt = "Notes:\n\(recent.map { describe($0) }.joined(separator: "\n\n").prefix(chat.isEmpty ? 8_000 : 6_000))"
            if let last = chat.last { prompt += "\n\nThe person just asked: \(last.question)\nThe answer was: \(last.answer.prefix(800))\nSuggest what they would want next. Don't repeat what was answered." }
            if let made = try? await AppleModel.suggest(rules: rules, prompt: prompt) {
                let clean = made.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty && $0.count < 80 && !asked.contains($0.lowercased()) }
                if !clean.isEmpty { return clean }
            }
        }
        return Array(standard(recent).filter { !asked.contains($0.lowercased()) }.prefix(3))
    }

    /// Used when no language model can write them.
    private static func standard(_ notes: [Recording]) -> [String] {
        let open = notes.contains { $0.tasks.contains { !$0.done } }
        let general = (open ? [tr("What do I still have to do?")] : []) + [tr("What was decided?"), tr("Write a short follow-up message"), tr("What questions are still open?"), tr("List the names and dates")]
        return notes.count == 1 ? general : notes.prefix(2).map { tr("Summarize “\($0.title)”") } + general
    }

    static func answer(_ question: String, notes: [Recording], attachments: [Attachment], hits: [Hit], previous: [(String, String)], using model: AskModel = .standard, written: (@MainActor (String) -> Void)? = nil) async throws -> String {
        let budget = budget(model)
        let defaults = UserDefaults.standard
        var rules = """
        You answer questions about a person's own recorded notes. Use only the notes and files given. \
        If they do not contain the answer, say so. Give the final decision when people changed their minds. \
        Answer in plain text without headings. Never state today's date; it is only for working out days. Today is \(Date.now.formatted(date: .complete, time: .shortened)).
        """
        rules += defaults.string(forKey: "style") == "Detailed" ? " Answer in detail." : " Answer in one to three sentences."
        if let language = defaults.string(forKey: "language"), language != "Same as recording" { rules += " Answer in \(language)." }
        else { rules += " Answer in the language of the question." }
        for (key, label) in [("name", "name"), ("role", "job"), ("industry", "industry")] {
            if let value = defaults.string(forKey: key), !value.isEmpty { rules += " The person's \(label): \(value)." }
        }
        var context = ""
        for case let .text(name, content, _) in attachments { context += "File “\(name)”:\n\(content.prefix(3_000))\n\n" }
        let chosen = attachments.compactMap { if case let .note(r) = $0 { r } else { nil } }
        for note in chosen {
            // Matching passages first, so an answer from late in a long recording isn't cut off.
            let found = hits.filter { $0.recording.key == note.key }.map { "\($0.segment.speaker): \($0.segment.text)" + ($0.next.map { " \($0.speaker): \($0.text)" } ?? "") }
            if !found.isEmpty { context += "Matching passages from “\(note.title)”:\n\(found.joined(separator: "\n"))\n\n" }
            context += describe(note, transcript: true) + "\n\n"
        }
        if chosen.isEmpty {
            if !hits.isEmpty {
                context += "Matching passages:\n" + hits.map { hit in
                    "[\(hit.recording.title)] \(hit.segment.speaker): \(hit.segment.text)" + (hit.next.map { " \($0.speaker): \($0.text)" } ?? "")
                }.joined(separator: "\n") + "\n\n"
            }
            for note in notes.sorted(by: { $0.date > $1.date }) where context.count < budget { context += describe(note) + "\n\n" }
        }
        let earlier = previous.suffix(2).map { "Earlier question: \($0.0)\nEarlier answer: \($0.1.prefix(400))" }.joined(separator: "\n")
        // Said again at the end, because small models forget what they read first.
        let wish = defaults.string(forKey: NoteLanguage.key).flatMap { $0 == NoteLanguage.same ? nil : "\nAnswer in \($0)." } ?? ""
        let prompt = "\(context.prefix(budget))\n\(earlier)\nQuestion: \(question)\(wish)"
        #if os(iOS)
        if model.place == .mac {
            do { return try await MacLink.shared.answer(rules: rules, prompt: prompt) }
            catch is MacUnreachable where isAvailable {}
        }
        #endif
        return try await write(rules: rules, prompt: prompt, using: model, written: written)
    }

    /// Asks the language model on this device, or the API provider.
    static func write(rules: String, prompt: String, using model: AskModel = .standard, written: (@MainActor (String) -> Void)? = nil) async throws -> String {
        if model.place == .api {
            guard let provider = model.account, provider.isUsable else { throw AppError(tr("Add your key for the provider in Settings first.")) }
            return try await provider.answer(rules: rules, prompt: prompt, written: written)
        }
        guard #available(iOS 26, macOS 26, *), isAvailable else { throw AppError(help) }
        return try await AppleModel.answer(rules: rules, prompt: prompt, written: written)
    }

    static func describe(_ note: Recording, transcript: Bool = false) -> String {
        var out = "Note “\(note.title)”, recorded \(note.date.formatted(date: .complete, time: .shortened))"
        if let summary = note.summary { out += "\nSummary: \(summary)" }
        for section in note.sections { out += "\n\(section.title): \(section.items.joined(separator: "; "))" }
        if note.sections.isEmpty, !note.points.isEmpty { out += "\nKey points: \(note.points.joined(separator: "; "))" }
        let open = note.tasks.filter { !$0.done }.map(\.title)
        if !open.isEmpty { out += "\nOpen tasks: \(open.joined(separator: "; "))" }
        if note.segments.isEmpty { out += "\nNot transcribed yet." }
        else if transcript { out += "\nTranscript\(note.pins.isEmpty ? "" : ", with ★ where the user marked something as important"):\n" + note.starredSegments.map { "\($0.speaker): \($0.text)" }.joined(separator: "\n") }
        return out
    }

    // MARK: Finding passages

    private static let stopWords: Set<String> = ["the", "and", "what", "when", "where", "who", "why", "how", "did", "does", "was", "were",
                                                 "are", "for", "about", "with", "that", "this", "say", "said", "you", "our", "have"]

    static func search(_ text: String, in recordings: [Recording]) -> [Hit] {
        let words = text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count > 2 && !stopWords.contains($0) }
        guard !words.isEmpty else { return [] }
        // Match on word stems so "release" also finds "releasing". Titles count half.
        let stems = words.map { $0.count > 5 ? String($0.dropLast()) : $0 }
        var scored: [(Hit, Double)] = []
        for recording in recordings {
            let title = recording.title.lowercased()
            for (index, segment) in recording.segments.enumerated() {
                let line = segment.text.lowercased()
                let inLine = stems.filter(line.contains).count
                guard inLine > 0 else { continue }
                let next = index + 1 < recording.segments.count ? recording.segments[index + 1] : nil
                scored.append((Hit(recording: recording, segment: segment, next: next), Double(inLine) + 0.5 * Double(stems.filter(title.contains).count)))
            }
        }
        return scored.sorted { $0.1 > $1.1 }.prefix(3).map(\.0)
    }

    // MARK: Reading attachments

    static func readText(_ url: URL) throws -> String {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let text = url.pathExtension.lowercased() == "pdf" ? PDFDocument(url: url)?.string ?? "" : try String(contentsOf: url, encoding: .utf8)
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        return text
    }

    static func readPhoto(_ data: Data) async throws -> String {
        let request = VNRecognizeTextRequest()
        try await Task.detached { try VNImageRequestHandler(data: data).perform([request]) }.value
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }
}
