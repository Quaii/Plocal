import SwiftUI

/// What shows on the Lock Screen and in the Dynamic Island while the recorder records, and why it may not.
struct LiveActivitySettings: View {
    @Environment(Recorder.self) private var recorder
    @Environment(\.scenePhase) private var phase
    @Environment(\.openURL) private var openURL
    @AppStorage(RecordingActivity.onKey) private var on = true
    @AppStorage(RecordingActivity.buttonsKey) private var buttons = true
    @AppStorage(ProgressActivity.onKey) private var progress = true
    @State private var problem = RecordingActivity.problem
    @State private var testing = false
    @State private var wasAway = false

    var body: some View {
        SettingsForm(Text("Lock Screen and Dynamic Island")) {
            SettingsSection {
                Toggle("Show running recordings", isOn: $on).switchTint()
                if on { Toggle("Pause and Stop buttons", isOn: $buttons).switchTint() }
            } footer: { Text("Shows the time of a recording on the Lock Screen, and in the Dynamic Island if your iPhone has one. iOS hides the island while Plocal itself is open.") }
            SettingsSection { Toggle("Show downloads and copying", isOn: $progress).switchTint() } footer: { Text("While the app is in the background, iOS doesn't tell it how far a download is. The remaining time is then worked out from the speed so far.") }
            if on {
                SettingsSection {
                    if let problem {
                        Label { Text(problem.text) } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
                        if problem == .turnedOff { Button("Open the Settings app") { openURL(URL(string: UIApplication.openSettingsURLString)!) } }
                    } else { Label { Text("Ready") } icon: { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) } }
                    Button { test() } label: { if testing { Text("End the test") } else { Text("Show a test") } }.disabled(problem == .turnedOff || problem == .missing)
                } header: { Text("Status") } footer: { if testing { Text("Go to the Home Screen or lock your iPhone now. The test ends when you come back.") } }
                SettingsSection {} footer: { Text("iOS only lets an app start this while it is open. If you start with the recorder's own button while Plocal is in the background, you get a notification instead. Tap it, and the recording appears here too.") }
            }
        }
        .onChange(of: on) { recorder.showActivity(); PhoneRecorder.shared.showActivity(); problem = RecordingActivity.problem }
        .onChange(of: progress) { if !progress { ProgressActivity.downloads.end(nil); ProgressActivity.copies.end(nil) } }
        .onChange(of: buttons) { recorder.showActivity(again: true); PhoneRecorder.shared.showActivity(again: true) }
        .onChange(of: phase) {
            if phase == .background { wasAway = true }
            if phase == .active { problem = RecordingActivity.problem; if wasAway { endTest() }; wasAway = false }
        }
        .onDisappear(perform: endTest)
    }

    private func test() {
        if testing { endTest(); return }
        RecordingActivity.showTest(recorder: recorder.name, picture: recorder.islandPicture)
        problem = RecordingActivity.problem
        testing = problem == nil
    }

    private func endTest() { testing = false; RecordingActivity.endTest() }
}
