import SwiftUI

/// Asks which recorder this is, when it can't show its serial number and the Plaud account doesn't settle it.
struct SerialSheet: View {
    @Environment(Recorder.self) private var recorder
    @Environment(\.dismiss) private var dismiss
    @State private var typed = ""

    var body: some View {
        NavigationStack {
            SettingsForm(Text("Which recorder is this?")) {
                if let choices = recorder.choices, !choices.isEmpty {
                    SettingsSection("Your recorders") {
                        ForEach(choices) { item in
                            Button { recorder.choose(serial: item.serial) } label: {
                                LabeledContent(item.name.isEmpty ? tr("Recorder") : item.name, value: item.serial)
                            }
                            .choiceRow()
                        }
                    }
                }
                SettingsSection {
                    TextField("Serial number", text: $typed).startsLikeText()
                        .textInputAutocapitalization(.characters).autocorrectionDisabled().font(.body.monospaced())
                    Button("Connect") { if let serial = AccountRecorder.clean(serial: typed) { recorder.choose(serial: serial) } }
                        .disabled(AccountRecorder.clean(serial: typed) == nil)
                } footer: { Text("You find it in the Plaud app in the recorder's settings. On a Note Pro it starts with 881.") }
            }
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}
