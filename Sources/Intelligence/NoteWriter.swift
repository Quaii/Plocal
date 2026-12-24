import Foundation

/// What the app writes about a recording.
struct NoteDraft: Codable, Equatable {
    var title: String
    var summary: String
    var points: [String]
    var tasks: [String]
    var sections: [NoteSection] = []
}

extension NoteDraft {
    /// API models leave out what they have nothing for.
    init(from decoder: Decoder) throws {
        let all = try decoder.container(keyedBy: CodingKeys.self)
        title = try all.decodeIfPresent(String.self, forKey: .title) ?? ""
        summary = try all.decode(String.self, forKey: .summary)
        points = try all.decodeIfPresent([String].self, forKey: .points) ?? []
        tasks = try all.decodeIfPresent([String].self, forKey: .tasks) ?? []
        sections = try all.decodeIfPresent([NoteSection].self, forKey: .sections) ?? []
    }
}

/// Writes titles, summaries, key points and tasks from a transcript.
@MainActor
enum NoteWriter {
    private static func rules(_ template: NoteTemplate, language: String?, hasMarks: Bool) -> String {
        var out = language.map { "You write in \($0). Every title, sentence, point and task has to be in \($0), also when these instructions or the transcript are in another language.\n" } ?? ""
        out += """
        You write notes about a recording from its transcript. Use only what was said and never add anything. \
        When people changed their minds, give the final decision. Speech recognition makes mistakes, so read past misheard words. \
        Write names and numbers exactly as in the transcript. A task needs a person who said it will be done. A decision, a rule or something that will not be done is not a task.
        """
        if !template.focus.isEmpty { out += " " + template.focus }
        if !template.sections.isEmpty { out += " Also sort what was said under these headings, using them exactly as written: \(template.sections.map { "“\($0)”" }.joined(separator: ", ")). Leave a heading empty when nothing fits." }
        if hasMarks { out += " The user marked the lines that start with ★ as important, so the note has to cover what they are about. Never write the ★ itself." }
        if language == nil { out += " Write in the language of the transcript." }
        return out
    }

    nonisolated static var language: String { UserDefaults.standard.string(forKey: NoteLanguage.key) ?? NoteLanguage.same }

    static func write(_ segments: [Segment], template: NoteTemplate = .general, language: String = NoteWriter.language) async throws -> NoteDraft {
        #if os(iOS)
        if Place.writing == .mac {
            do { return try await MacLink.shared.write(segments, template: template, language: language) }
            catch is MacUnreachable where Assistant.isAvailable {} // The iPhone writes it instead.
        }
        #endif
        let target = NoteLanguage.target(language, for: segments)
        let rules = rules(template, language: target?.name, hasMarks: segments.contains { $0.text.hasPrefix("★") }), ending = target.map { "\n\nWrite the note in \($0.name)." } ?? ""
        if Place.writing == .api {
            guard let provider = Account.active(.writing), provider.isUsable else { throw AppError(tr("Add your key for the provider in Settings first.")) }
            let form = " Reply with one JSON object only: {\"title\": three to seven words that name the work to do or the subject, without a date, \"summary\": two to four sentences, \"points\": up to 6 short sentences, \"tasks\": up to 8 things somebody said will be done, or an empty list" + (template.sections.isEmpty ? "}." : ", \"sections\": [{\"title\": the heading, \"items\": short sentences}]}.")
            let made = try parse(try await provider.answer(rules: rules + form, prompt: "Transcript:\n" + Transcript.parts(segments, size: .max).joined() + ending))
            return clean(await translated(made, to: target) { rules, text in try parse(try await provider.answer(rules: rules + form, prompt: text)) }, template)
        }
        guard #available(iOS 26, macOS 26, *), Assistant.isAvailable else { throw AppError(Assistant.help) }
        let made = try await AppleModel.note(rules: rules, segments: segments, sections: !template.sections.isEmpty, ending: ending)
        return clean(await translated(made, to: target) { rules, text in try await AppleModel.draft(rules, text, sections: !made.sections.isEmpty) }, template)
    }

    /// Small models sometimes slip into English. Then the note is translated, and kept as it is only if that fails too.
    static func translated(_ draft: NoteDraft, to target: (name: String, code: String)?, with make: (_ rules: String, _ text: String) async throws -> NoteDraft) async -> NoteDraft {
        func isWrong(_ note: NoteDraft) -> Bool {
            guard let target, let found = NoteLanguage.detect(([note.summary] + note.points + note.sections.flatMap(\.items)).joined(separator: "\n")) else { return false }
            return found != target.code
        }
        guard let target, isWrong(draft) else { return draft }
        var text = "Title: \(draft.title)\nSummary: \(draft.summary)\nPoints:\n" + draft.points.map { "- \($0)" }.joined(separator: "\n") + "\nTasks:\n" + draft.tasks.map { "- \($0)" }.joined(separator: "\n")
        for section in draft.sections { text += "\nHeading: \(section.title)\n" + section.items.map { "- \($0)" }.joined(separator: "\n") }
        let rules = "You translate notes into \(target.name). Translate every title, sentence, point and task completely. Add nothing and leave nothing out. Keep names, numbers and headings exactly as they are."
        guard var made = try? await make(rules, text + "\n\nTranslate this note into \(target.name)."), !isWrong(made), !made.summary.isEmpty else {
            PlaudLog.write("the note stayed in another language than \(target.name)")
            return draft
        }
        if made.sections.count == draft.sections.count { for index in made.sections.indices { made.sections[index].title = draft.sections[index].title } } else { made.sections = draft.sections }
        // A task that got lost would be worse than one in the wrong language.
        if made.tasks.count != draft.tasks.count { made.tasks = draft.tasks }
        return made
    }

    /// Finds the JSON even when the model wraps it in other text.
    static func parse(_ text: String) throws -> NoteDraft {
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end,
              let made = try? JSONDecoder().decode(NoteDraft.self, from: Data(text[start...end].utf8)) else { throw AppError(tr("The provider's answer couldn't be read.")) }
        return made
    }

    static func clean(_ draft: NoteDraft, _ template: NoteTemplate = .general) -> NoteDraft {
        func tidy(_ list: [String]) -> [String] {
            var seen = Set<String>()
            return list.map { $0.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "-•*★"))) }
                .filter { !$0.isEmpty && seen.insert($0.lowercased().filter(\.isLetter)).inserted }
        }
        return NoteDraft(title: draft.title.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"“”."))),
                         summary: draft.summary.trimmingCharacters(in: .whitespacesAndNewlines), points: tidy(draft.points), tasks: tidy(draft.tasks),
                         // Only the headings that were asked for, in their order.
                         sections: template.sections.compactMap { heading in
                             let items = tidy(draft.sections.filter { $0.title.localizedCaseInsensitiveCompare(heading) == .orderedSame }.flatMap(\.items))
                             return items.isEmpty ? nil : NoteSection(title: heading, items: items)
                         })
    }
}
