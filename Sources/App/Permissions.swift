import ActivityKit
import AVFoundation
import CoreBluetooth
import Network
import SwiftUI

/// In the order the introduction asks for them, the required one first.
enum Permission: String, CaseIterable, Identifiable {
    case bluetooth, microphone, notifications, network, activities
    var id: Self { self }

    var title: String {
        switch self { case .bluetooth: "Bluetooth"; case .microphone: tr("Microphone"); case .notifications: tr("Notifications"); case .network: tr("Local network"); case .activities: tr("Live Activities") }
    }
    var symbol: String {
        switch self { case .bluetooth: "dot.radiowaves.left.and.right"; case .microphone: "mic.fill"; case .notifications: "bell.fill"; case .network: "network"; case .activities: "platter.filled.top.iphone" }
    }
    var reason: String {
        switch self {
        case .bluetooth: tr("Connects to your recorder and copies recordings.")
        case .microphone: tr("For recording with your iPhone and dictating questions.")
        case .notifications: tr("Reminds you of open tasks and says when a note is ready.")
        case .network: tr("For copying over Wi-Fi and for your Mac.")
        case .activities: tr("Shows recordings and downloads in the Dynamic Island. iOS may ask once more on the Lock Screen.")
        }
    }
    /// What doesn't work without it.
    var loss: String {
        switch self {
        case .bluetooth: tr("Bluetooth is turned off for this app. Without it the app can't reach your recorder, so no recording can be copied.")
        case .microphone: tr("You turned off the microphone. Without it you can't record with your iPhone, dictate a question or teach the app your voice.")
        case .notifications: tr("You turned off notifications. Without them the app can't remind you of open tasks or tell you when a note is ready.")
        case .network: tr("You turned off the local network. Without it the app can't copy over Wi-Fi or work with your Mac.")
        case .activities: tr("Live Activities are turned off. Without them recordings and downloads don't show on the Lock Screen or in the Dynamic Island.")
        }
    }
}

/// Everything iOS asks the user about. Nothing here asks by itself.
@MainActor @Observable
final class Permissions {
    enum Answer { case open, allowed, denied }

    private(set) var bluetooth = Answer.open
    private(set) var microphone = Answer.open
    private(set) var activities = Answer.allowed
    /// iOS doesn't tell this one, so the app finds out by looking for itself on the network.
    private(set) var network: Answer
    private(set) var isAsking = false
    private var leftOff = Set(UserDefaults.standard.stringArray(forKey: "leftOff") ?? [])
    @ObservationIgnored private var manager: CBCentralManager?

    init() {
        network = switch UserDefaults.standard.object(forKey: "localNetwork") as? Bool { case true: .allowed; case false: .denied; default: .open }
        read()
    }

    func read() {
        bluetooth = switch CBCentralManager.authorization { case _ where Recorder.isDemo: .allowed; case .notDetermined: .open; case .allowedAlways: .allowed; default: .denied }
        microphone = switch AVAudioApplication.shared.recordPermission { case .undetermined: .open; case .granted: .allowed; default: .denied }
        activities = ActivityAuthorizationInfo().areActivitiesEnabled ? .allowed : .denied
    }

    func answer(_ item: Permission, _ notifications: Notifications) -> Answer {
        switch item {
        case .bluetooth: bluetooth
        case .microphone: microphone
        case .notifications: notifications.isAllowed ? .allowed : notifications.status == .denied ? .denied : .open
        case .network: network
        case .activities: activities
        }
    }

    func ask(_ item: Permission, _ notifications: Notifications) async {
        switch item {
        case .bluetooth: await askBluetooth()
        case .microphone: await askMicrophone()
        case .notifications: isAsking = true; await notifications.ask(); isAsking = false
        case .network: await askNetwork()
        case .activities: read()
        }
    }

    /// What the introduction still has to bring up: open questions, and what was turned off without a second thought.
    func isPending(_ item: Permission, _ notifications: Notifications) -> Bool {
        switch answer(item, notifications) { case .open: true; case .allowed: false; case .denied: !leftOff.contains(item.rawValue) }
    }

    /// The user was told what is missing without it and wants it off anyway.
    func leaveOff(_ item: Permission) { leftOff.insert(item.rawValue); UserDefaults.standard.set(Array(leftOff), forKey: "leftOff") }

    func askBluetooth() async {
        isAsking = true
        defer { isAsking = false }
        manager = CBCentralManager()
        while CBCentralManager.authorization == .notDetermined { do { try await Task.sleep(for: .milliseconds(200)) } catch { break } }
        manager = nil
        read()
    }

    func askMicrophone() async {
        isAsking = true
        defer { isAsking = false }
        _ = await AVAudioApplication.requestRecordPermission()
        read()
    }

    func askNetwork() async {
        isAsking = true
        defer { isAsking = false }
        let type = "_lpcheck._tcp"
        guard let listener = try? NWListener(using: .tcp) else { return }
        listener.service = NWListener.Service(name: UUID().uuidString, type: type)
        listener.newConnectionHandler = { $0.cancel() }
        let browser = NWBrowser(for: .bonjour(type: type, domain: nil), using: .tcp)
        listener.start(queue: .main); browser.start(queue: .main)
        defer { listener.cancel(); browser.cancel() }
        var answer: Bool?, waited = 0, refused = 0
        while answer == nil, waited < 40, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(250))
            if !browser.browseResults.isEmpty { answer = true; break }
            // While the question is on screen the app isn't active, and iOS already says no.
            guard UIApplication.shared.applicationState == .active else { waited = 0; refused = 0; continue }
            waited += 1
            if case .waiting(.dns(let code)) = browser.state, code == DNSServiceErrorType(kDNSServiceErr_PolicyDenied) { refused += 1 } else { refused = 0 }
            if refused >= 8 { answer = false }
        }
        guard let answer else { return }
        network = answer ? .allowed : .denied
        UserDefaults.standard.set(answer, forKey: "localNetwork")
    }
}

/// One row for each permission, in the introduction and in Settings.
struct PermissionRows: View {
    let permissions: Permissions
    /// The one iOS is asking for now.
    var asking: Permission?
    /// Only the names, so all of them fit on one screen.
    var isShort = false
    @Environment(Notifications.self) private var notifications
    @Environment(\.openURL) private var openURL

    var body: some View {
        ForEach(Permission.allCases) { item in
            let answer = permissions.answer(item, notifications)
            HStack(alignment: .center, spacing: 14) {
                Image(systemName: item.symbol).font(isShort ? .body : .title3).frame(width: 30).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title).font(.headline)
                    if !isShort { Text(answer == .denied ? tr("Turned off. You can change this in the Settings app.") : item.reason).font(.subheadline).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 0)
                switch answer {
                case _ where asking == item: ProgressView()
                case .allowed: Image(systemName: "checkmark.circle.fill").font(.title2).foregroundStyle(.green).accessibilityLabel("Allowed")
                case .open where isShort: Image(systemName: "circle").font(.title2).foregroundStyle(.quaternary).accessibilityLabel("Not asked yet")
                case .open: Button("Allow") { Task { await permissions.ask(item, notifications) } }.buttonStyle(.bordered).tint(.primary).disabled(permissions.isAsking).accessibilityLabel("Allow \(item.title)")
                case .denied: Button("Settings") { openURL(URL(string: UIApplication.openSettingsURLString)!) }.buttonStyle(.bordered).tint(.primary).accessibilityLabel("Open the Settings app")
                }
            }
        }
    }
}

struct PermissionSettings: View {
    @State private var permissions = Permissions()
    @Environment(Notifications.self) private var notifications
    @Environment(\.scenePhase) private var phase

    var body: some View {
        SettingsForm(Text("Permissions")) { SettingsSection { PermissionRows(permissions: permissions) } footer: { Text("Only Bluetooth is required.") } }
            .onChange(of: phase) { if phase == .active { permissions.read(); Task { await notifications.readStatus() } } }
    }
}
