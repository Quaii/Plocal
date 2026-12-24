import SwiftUI

/// Shown while the recorder's Wi-Fi is on and the iPhone hasn't joined it yet.
struct JoinSheet: View {
    @Environment(Recorder.self) private var recorder
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Join the recorder's Wi-Fi").font(.title2.bold())
            Text("If iOS asks to join, accept. Otherwise open the Settings app, tap Wi-Fi, choose this network and come back.").foregroundStyle(.secondary)
            if case .join(let network) = recorder.fast {
                VStack(spacing: 14) {
                    LabeledContent("Network", value: network.name)
                    Divider()
                    HStack {
                        LabeledContent("Password") { Text(network.password).monospaced().textSelection(.enabled) }
                        Button(copied ? tr("Copied") : tr("Copy")) { UIPasteboard.general.string = network.password; copied = true }.buttonStyle(.bordered).tint(.primary)
                    }
                }
                .padding(16).background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 18))
            }
            HStack(spacing: 10) { ProgressView(); Text("Waiting for the recorder").foregroundStyle(.secondary) }
            Spacer(minLength: 0)
            Button { recorder.stopSync() } label: { Text("Cancel").frame(maxWidth: .infinity) }.buttonStyle(.bordered).tint(.primary).controlSize(.large)
        }
        .padding(24)
        .presentationDetents([.medium, .large])
    }
}
