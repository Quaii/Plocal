import SwiftData
import SwiftUI

/// Connecting the iPhone to the user's Mac.
struct MacSettings: View {
    @Environment(\.modelContext) private var context
    @State private var code = ""
    @State private var reachable: Bool?
    @State private var forgetting = false

    var body: some View {
        @Bindable var link = MacLink.shared
        SettingsForm(Text("Mac")) {
            if let mac = link.paired {
                SettingsSection {
                    LabeledContent(mac.name, value: reachable.map { $0 ? tr("In reach") : tr("Not in reach") } ?? tr("Checking"))
                    PageLink { TranscriptionSettings() } label: { Text("Choose what it does") }
                } footer: { if reachable == false { Text(MacUnreachable().localizedDescription) } }
                SettingsSection {
                    Toggle("Keep notes on the Mac", isOn: $link.keepsNotes).switchTint()
                    if link.keepsNotes { Button("Send all notes now", action: sendAll).disabled(reachable != true) }
                } footer: { Text("Finished notes and their sound are copied into Plocal on your Mac. Notes wait until it is in reach.") }
                SettingsSection { Button("Disconnect this Mac", role: .destructive) { forgetting = true } }
            } else {
                SettingsSection {
                    Text("Open Plocal on your Mac, choose Settings and then iPhone. Scan the QR code there with the Camera app, or type the code.")
                    TextField("Code", text: $code).startsLikeText().textInputAutocapitalization(.characters).autocorrectionDisabled().font(.body.monospaced())
                    Button("Connect") { if let code = Pairing.clean(code) { link.offered = Pairing(code: code, name: tr("your Mac")) } }.disabled(Pairing.clean(code) == nil)
                } footer: { Text("Your Mac can then transcribe recordings and write notes for the iPhone. They talk directly over your own network, encrypted.") }
            }
        }
        .task(id: link.paired) { reachable = nil; if link.paired != nil { reachable = await link.isReachable() } }
        .refreshable { reachable = await link.isReachable() }
        .confirmationDialog("Disconnect this Mac?", isPresented: $forgetting, titleVisibility: .visible) {
            Button("Disconnect", role: .destructive) { link.forget() }
        } message: { Text("Notes that are already on the Mac stay there.") }
    }

    private func sendAll() {
        for note in (try? context.fetch(FetchDescriptor<Recording>(predicate: #Predicate { !$0.isTrashed && $0.summary != nil }))) ?? [] { MacLink.shared.send(note) }
    }
}

/// Asks before connecting, because any QR code could open this.
struct PairSheet: View {
    let pairing: Pairing
    @Environment(\.dismiss) private var dismiss
    @Environment(SpeechModels.self) private var models
    @State private var working = false
    @State private var problem: String?

    var body: some View {
        VStack(spacing: 16) {
            Spacer(minLength: 0)
            Image(systemName: "laptopcomputer").font(.system(size: 56)).accessibilityHidden(true)
            Text("Connect to \(pairing.name)?").font(.title2.bold()).multilineTextAlignment(.center)
            Text(problem ?? tr("Only continue if the code is from your own Mac. It will receive the recordings it works on.")).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Spacer(minLength: 0)
            Button(action: connect) {
                Group { if working { ProgressView() } else { Text("Connect") } }.font(.headline).onAccent().frame(maxWidth: .infinity).frame(height: 52)
                    .background(Color.primary, in: .capsule)
            }
            .buttonStyle(.plain).disabled(working)
            Button("Cancel") { dismiss() }.padding(.bottom, 4)
        }
        .padding(24)
        .presentationDetents([.medium])
    }

    private func connect() {
        working = true
        problem = nil
        Task {
            do {
                try await MacLink.shared.pair(pairing)
                // The Mac is faster, and the iPhone still takes over when the Mac is away.
                if Place.speech == .device { Work.speech.use(.mac) }
                if Place.writing == .device, !Assistant.isAvailable { Work.writing.use(.mac) }
                models.becameReady()
                dismiss()
            } catch { problem = error.localizedDescription }
            working = false
        }
    }
}
