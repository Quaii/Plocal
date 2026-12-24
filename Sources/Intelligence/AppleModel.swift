import Foundation
import FoundationModels

/// The language model built into iOS 26 and later. It runs on the iPhone and needs Apple Intelligence.
@available(iOS 26, macOS 26, *)
@MainActor
enum AppleModel {
    @Generable
    struct Suggestions {
        @Guide(description: "Three different short questions or requests, at most seven words each", .count(3))
        var items: [String]
    }

    @Generable
    struct Note {
        @Guide(description: "A title of three to seven words that tells this recording apart from others. If it is mostly about work to do, name the work, otherwise name the subject. No date, and no words like meeting, recording or note on their own")
        var title: String
        @Guide(description: "Two to four sentences on what was said and decided")
        var summary: String
        @Guide(description: "The most important facts and decisions, each one short sentence", .maximumCount(6))
        var points: [String]
        @Guide(description: "Things somebody said they or another person will do. Empty if there are none", .maximumCount(8))
        var tasks: [String]
    }

    @Generable
    struct Section {
        @Guide(description: "One of the given headings, exactly as written")
        var title: String
        @Guide(description: "What was said about it, as short sentences", .maximumCount(6))
        var items: [String]
    }

    /// A note with the headings of a template.
    @Generable
    struct SectionedNote {
        var note: Note
        @Guide(description: "One entry for each given heading", .maximumCount(8))
        var sections: [Section]
    }

    nonisolated static var isAvailable: Bool { SystemLanguageModel.default.isAvailable }
    /// False on devices that will never have it.
    nonisolated static var isPossible: Bool { if case .unavailable(.deviceNotEligible) = SystemLanguageModel.default.availability { false } else { true } }

    static func suggest(rules: String, prompt: String) async throws -> [String] {
        try await LanguageModelSession(instructions: rules).respond(to: prompt, generating: Suggestions.self).content.items
    }

    static func answer(rules: String, prompt: String, written: (@MainActor (String) -> Void)? = nil) async throws -> String {
        let session = LanguageModelSession(instructions: rules)
        guard let written else { return try await session.respond(to: prompt).content }
        var made = ""
        for try await part in session.streamResponse(to: prompt) { made = part.content; written(made) }
        return made
    }

    /// The model reads about 4,000 tokens at once, so long recordings are read in parts.
    static func note(rules: String, segments: [Segment], sections: Bool = false, ending: String = "") async throws -> NoteDraft {
        var size = 6_000
        while true {
            do { return try await note(rules: rules, segments: segments, sections: sections, ending: ending, size: size) }
            catch LanguageModelSession.GenerationError.exceededContextWindowSize where size > 1_500 { size /= 2 }
        }
    }

    private static func note(rules: String, segments: [Segment], sections: Bool, ending: String, size: Int) async throws -> NoteDraft {
        var drafts: [NoteDraft] = []
        for part in Transcript.parts(segments, size: size) { drafts.append(try await draft(rules, "Transcript:\n\(part)\(ending)", sections: sections)) }
        guard drafts.count > 1 else { return drafts.first ?? NoteDraft(title: "", summary: "", points: [], tasks: []) }
        // Tasks are kept from each part, because a summary of summaries would lose some.
        let tasks = drafts.flatMap(\.tasks), parts = drafts.flatMap(\.sections)
        while drafts.count > 1 {
            var merged: [NoteDraft] = []
            for start in stride(from: 0, to: drafts.count, by: 4) {
                let group = drafts[start..<min(start + 4, drafts.count)]
                if group.count == 1 { merged.append(group[start]); continue }
                let text = group.map { "Part:\n\($0.summary)\n" + $0.points.map { "- \($0)" }.joined(separator: "\n") }.joined(separator: "\n\n")
                merged.append(try await draft(rules, "These are notes on the parts of one recording, in order. Combine them into one note.\n\n\(text)\(ending)"))
            }
            drafts = merged
        }
        drafts[0].tasks = tasks
        drafts[0].sections = parts
        return drafts[0]
    }

    static func draft(_ rules: String, _ prompt: String, sections: Bool = false) async throws -> NoteDraft {
        // This setting is meant for rewriting the user's own text, so an ordinary meeting isn't refused.
        let session = LanguageModelSession(model: SystemLanguageModel(guardrails: .permissiveContentTransformations), instructions: rules)
        if sections {
            let made = try await session.respond(to: prompt, generating: SectionedNote.self, options: GenerationOptions(temperature: 0.2)).content
            return NoteDraft(title: made.note.title, summary: made.note.summary, points: made.note.points, tasks: made.note.tasks, sections: made.sections.map { NoteSection(title: $0.title, items: $0.items) })
        }
        let made = try await session.respond(to: prompt, generating: Note.self, options: GenerationOptions(temperature: 0.2)).content
        return NoteDraft(title: made.title, summary: made.summary, points: made.points, tasks: made.tasks)
    }
}
