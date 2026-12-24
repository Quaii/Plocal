import SwiftUI

/// Which template new notes use, and the user's own templates.
struct TemplateSettings: View {
    @State private var editing: NoteTemplate?
    private var templates: Templates { .shared }

    var body: some View {
        SettingsForm(Text("Note template")) {
            SettingsSection {
                ForEach(NoteTemplate.builtIn) { row($0) }
            } footer: { Text("New notes use the ticked template. You can choose another one for a single note in its menu.") }
            SettingsSection("Your templates") {
                ForEach(templates.own) { template in
                    HStack {
                        row(template)
                        Button("Edit") { editing = template }.buttonStyle(.borderless)
                    }
                }
                Button("New template") { editing = NoteTemplate(name: "", symbol: "doc.badge.gearshape") }
            }
        }
        .sheet(item: $editing) { TemplateEditor(template: $0) }
    }

    private func row(_ template: NoteTemplate) -> some View {
        ChoiceRow(isPicked: templates.template(nil).id == template.id) { templates.defaultID = template.id } label: {
            Image(systemName: template.symbol).frame(width: 26).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(template.label)
                if !template.sections.isEmpty { Text(template.headings).font(.footnote).foregroundStyle(.secondary).lineLimit(1) }
            }
        }
    }
}

struct TemplateEditor: View {
    @State var template: NoteTemplate
    @Environment(\.dismiss) private var dismiss

    private var cleaned: NoteTemplate {
        var new = template
        new.name = new.name.trimmingCharacters(in: .whitespaces)
        var seen = Set<String>()
        new.sections = new.sections.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
        return new
    }

    var body: some View {
        NavigationStack {
            SettingsForm(Text(template.name.isEmpty ? tr("New template") : template.name)) {
                SettingsSection { TextField("Name", text: $template.name).startsLikeText() }
                SettingsSection {
                    TextField("For example: This is a doctor's visit. Note every medicine.", text: $template.focus, axis: .vertical).startsLikeText().lineLimit(3...8)
                } header: { Text("What to pay attention to") }
                SettingsSection {
                    ForEach(template.sections.indices, id: \.self) { index in
                        HStack {
                            TextField("Heading", text: Binding(get: { template.sections.indices.contains(index) ? template.sections[index] : "" }, set: { if template.sections.indices.contains(index) { template.sections[index] = $0 } })).startsLikeText()
                            Button("Remove", systemImage: "minus.circle") { template.sections.remove(at: index) }.labelStyle(.iconOnly).buttonStyle(.borderless)
                        }
                    }
                    if template.sections.count < 8 { Button("Add heading") { template.sections.append("") } }
                } header: { Text("Headings") } footer: { Text("Every note also has a title, a summary and tasks.") }
                if Templates.shared.own.contains(where: { $0.id == template.id }) {
                    SettingsSection { Button("Delete template", role: .destructive) { Templates.shared.remove(template); dismiss() } }
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { Templates.shared.save(cleaned); dismiss() }.disabled(cleaned.name.isEmpty) }
            }
        }
        #if os(macOS)
        .frame(width: 480, height: 460)
        #endif
    }
}

/// Chooses the template of one note and writes it again.
struct TemplateMenu: View {
    let recording: Recording
    @Environment(NoteProcessor.self) private var processor

    var body: some View {
        let current = Templates.shared.template(recording.templateID)
        Menu("Template: \(current.label)", systemImage: current.symbol) {
            ForEach(Templates.shared.all) { template in
                Button {
                    recording.templateID = template.id
                    try? recording.modelContext?.save()
                    if !recording.segments.isEmpty { processor.process(recording, again: true) }
                } label: { Label(template.label, systemImage: template.id == current.id ? "checkmark" : template.symbol) }
            }
        }
    }
}
