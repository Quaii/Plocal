import SwiftUI

/// Three separate languages: of the app, of the people in the recordings, and of the notes.
struct LanguageSettings: View {
    @AppStorage(AppLanguage.key) private var app = AppLanguage.system
    @AppStorage(NoteLanguage.key) private var notes = NoteLanguage.same
    @AppStorage(SpokenLanguages.key) private var spoken = ""

    var body: some View {
        SettingsForm(Text("Language")) {
            SettingsSection {
                RowPicker("App language", selection: Binding(get: { app }, set: { AppLanguage.choose($0) })) { ForEach(AppLanguage.allCases) { Text($0.name).tag($0) } }
            } footer: { Text("Only the app's own texts. System questions follow the next time the app starts.") }
            SettingsSection {
                PageLink { SpokenLanguageSettings() } label: { LabeledContent("Spoken languages", value: SpokenLanguages.summary(spoken.split(separator: ",").map(String.init))) }
            } footer: { Text("What people speak in your recordings.") }
            SettingsSection {
                NoteLanguagePicker(language: $notes)
            } footer: { Text("For titles, summaries, tasks and answers. Transcripts always stay in the language that was spoken.") }
        }
    }
}

struct NoteLanguagePicker: View {
    @Binding var language: String
    var body: some View { RowPicker("Note language", selection: $language) { ForEach(NoteLanguage.all, id: \.self) { Text(NoteLanguage.name($0)).tag($0) } } }
}

struct SpokenLanguageSettings: View {
    @AppStorage(SpokenLanguages.key) private var stored = ""
    @Environment(SpeechModels.self) private var models
    @State private var query = ""
    private var chosen: [String] { stored.split(separator: ",").map(String.init) }
    private static var sorted: [String] { SpokenLanguages.all.map { ($0, SpokenLanguages.name($0)) }.sorted { $0.1.localizedStandardCompare($1.1) == .orderedAscending }.map(\.0) }
    private var found: [String] {
        let all = chosen + Self.sorted.filter { !chosen.contains($0) }
        return query.isEmpty ? all : all.filter { SpokenLanguages.name($0).localizedStandardContains(query) || Locale(identifier: "en").localizedString(forLanguageCode: $0)?.localizedStandardContains(query) == true }
    }

    var body: some View {
        SettingsForm(Text("Spoken languages")) {
            SettingsSection { row(tr("Automatic"), ticked: chosen.isEmpty) { stored = "" } } footer: { Text("The language is recognised by itself. Good if your recordings are in different languages.") }
            if let gap = models.gap { SettingsSection { Text(gap) } }
            SettingsSection {
                TextField("Search languages", text: $query).autocorrectionDisabled().submitLabel(.done)
                ForEach(found, id: \.self) { code in
                    row(SpokenLanguages.name(code), ticked: chosen.contains(code), main: chosen.count > 1 && chosen.first == code) {
                        stored = (chosen.contains(code) ? chosen.filter { $0 != code } : chosen + [code]).joined(separator: ",")
                    }
                }
            } header: { Text("Languages") } footer: { Text("Tick German alone if you speak German with some English words, so the transcript stays German. Tick several if whole parts are in another language. The first one you tick is the main one. Not every speech model can be held to a language: the page of each one says so.") }
        }
    }

    private func row(_ name: String, ticked: Bool, main: Bool = false, action: @escaping () -> Void) -> some View {
        ChoiceRow(isPicked: ticked) { withAnimation(.quick) { action() } } label: {
            Text(name)
            if main { Text("Main").font(.footnote).foregroundStyle(.secondary) }
        }
    }
}
