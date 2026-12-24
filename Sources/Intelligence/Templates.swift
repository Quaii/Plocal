import Foundation
import Observation

/// What a note should pay attention to, and the headings it should have.
struct NoteTemplate: Codable, Identifiable, Hashable {
    var id = UUID().uuidString
    var name: String
    var symbol = "doc.text"
    var focus = ""
    var sections: [String] = []

    /// The built-in ones are named in the app's language, the user's own as they wrote them.
    private var isBuiltIn: Bool { Self.builtIn.contains { $0.id == id } }
    var label: String { isBuiltIn ? tr(String.LocalizationValue(name)) : name }
    var headings: String { sections.map { isBuiltIn ? tr(String.LocalizationValue($0)) : $0 }.listed }

    static let general = NoteTemplate(id: "general", name: "General", symbol: "doc.text")
    static let builtIn: [NoteTemplate] = [
        general,
        NoteTemplate(id: "meeting", name: "Meeting", symbol: "person.3", focus: "This is a meeting. Say what was decided and why.", sections: ["Decisions", "Discussion", "Open questions"]),
        NoteTemplate(id: "one-on-one", name: "One-on-one", symbol: "person.2", focus: "This is a talk between two people who work together.", sections: ["Progress", "Problems", "Feedback", "Agreed"]),
        NoteTemplate(id: "interview", name: "Interview", symbol: "quote.bubble", focus: "This is an interview. Keep what the interviewed person said apart from the questions.", sections: ["Background", "Main answers", "Notable quotes"]),
        NoteTemplate(id: "lecture", name: "Lecture", symbol: "graduationcap", focus: "This is a lecture. Explain the subject so that it can be learned from the note.", sections: ["Main ideas", "Terms explained", "Examples"]),
        NoteTemplate(id: "call", name: "Phone call", symbol: "phone", focus: "This is a phone call. Say who called about what.", sections: ["Reason for the call", "Agreed", "Numbers and dates"]),
        NoteTemplate(id: "sales", name: "Customer talk", symbol: "briefcase", focus: "This is a talk with a customer.", sections: ["What the customer needs", "Objections", "Budget and timing", "Next step"]),
        NoteTemplate(id: "idea", name: "Voice memo", symbol: "lightbulb", focus: "One person is thinking out loud. Put the thoughts in order and leave out repetition.", sections: ["The idea", "Details", "To find out"]),
    ]
}

/// The built-in templates and the user's own.
@MainActor @Observable
final class Templates {
    static let shared = Templates()

    private(set) var own: [NoteTemplate] { didSet { UserDefaults.standard.set(try? JSONEncoder().encode(own), forKey: "templates") } }
    var defaultID: String { didSet { UserDefaults.standard.set(defaultID, forKey: "defaultTemplate") } }
    var all: [NoteTemplate] { NoteTemplate.builtIn + own }

    init() {
        own = UserDefaults.standard.data(forKey: "templates").flatMap { try? JSONDecoder().decode([NoteTemplate].self, from: $0) } ?? []
        defaultID = UserDefaults.standard.string(forKey: "defaultTemplate") ?? NoteTemplate.general.id
    }

    func template(_ id: String?) -> NoteTemplate { all.first { $0.id == id } ?? all.first { $0.id == defaultID } ?? .general }

    func save(_ template: NoteTemplate) {
        if let index = own.firstIndex(where: { $0.id == template.id }) { own[index] = template } else { own.append(template) }
    }

    func remove(_ template: NoteTemplate) { own.removeAll { $0.id == template.id } }
}
