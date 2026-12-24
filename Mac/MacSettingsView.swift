import CoreImage.CIFilterBuiltins
import SwiftUI

struct MacSettingsView: View {
    var body: some View {
        TabView {
            PhonePage().tabItem { Label("iPhone", systemImage: "iphone") }
            NavigationStack { TranscriptionSettings() }.tabItem { Label("Transcription and AI", systemImage: "waveform") }
            NavigationStack { TemplateSettings() }.tabItem { Label("Templates", systemImage: "doc.text") }
            NavigationStack { LanguageSettings() }.tabItem { Label("Language", systemImage: "globe") }
            NavigationStack { PersonalSettings() }.tabItem { Label("Profile", systemImage: "person") }
            NavigationStack { CreditsView() }.tabItem { Label("Credits", systemImage: "heart") }
        }
        .frame(width: 560, height: 520)
    }
}

/// Shows the code that connects an iPhone.
private struct PhonePage: View {
    @Environment(Desk.self) private var desk
    @Environment(SpeechModels.self) private var models
    @State private var replacing = false

    var body: some View {
        VStack(spacing: 14) {
            if let code = Self.qr(desk.pairing.link.absoluteString) {
                Image(decorative: code, scale: 1).interpolation(.none).resizable().frame(width: 210, height: 210).padding(10).background(.white, in: .rect(cornerRadius: 14))
                    .accessibilityElement().accessibilityLabel("QR code to connect your iPhone")
            }
            Text(Pairing.spaced(desk.pairing.code)).font(.title3.monospaced()).textSelection(.enabled)
            Text("Scan this with the Camera app on your iPhone, or type the code there in Settings, under Devices. Both need to be on the same network. Whoever has this code can use this Mac for transcribing, so don't share it.")
                .foregroundStyle(.secondary).multilineTextAlignment(.center)
            Text(desk.server.problem ?? (desk.server.isRunning ? tr("Ready for your iPhone") : tr("Starting"))).font(.callout)
            if models.usable == nil { Text("Download a speech model under Transcription and AI, so this Mac can transcribe.").font(.callout).foregroundStyle(.orange) }
            Button("New code") { replacing = true }
        }
        .padding(28)
        .confirmationDialog("Make a new code?", isPresented: $replacing) { Button("New code") { desk.makeNewCode() } } message: { Text("An iPhone that is connected now has to scan the new one.") }
    }

    private static func qr(_ text: String) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        return filter.outputImage.flatMap { CIContext().createCGImage($0, from: $0.extent) }
    }
}
