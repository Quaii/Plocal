import SwiftData
import SwiftUI

enum SettingsPage: Hashable { case root, appearance, profile, devices, recorder, transcription, language, mac, activity, notifications, storage, permissions, recorderFiles, voices, credits }

struct SettingsDestination: View {
    let page: SettingsPage
    var body: some View {
        switch page {
        case .root: SettingsView()
        case .appearance: AppearanceSettings()
        case .recorder: RecorderSettings()
        case .transcription: TranscriptionSettings()
        case .mac: MacSettings()
        case .notifications: NotificationSettings()
        case .profile: PersonalSettings()
        case .devices: DeviceSettings()
        case .language: LanguageSettings()
        case .activity: LiveActivitySettings()
        case .storage: StorageSettings()
        case .permissions: PermissionSettings()
        case .recorderFiles: RecorderFilesView()
        case .voices: VoiceSettings()
        case .credits: CreditsView()
        }
    }
}

struct SettingsView: View {
    @Environment(Recorder.self) private var recorder
    @Environment(SpeechModels.self) private var models
    @Environment(Notifications.self) private var notifications
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<Recording> { $0.isSample }) private var samples: [Recording]
    @AppStorage("theme") private var theme = Theme.system
    @AppStorage("finishedOnboarding") private var finishedOnboarding = true
    @AppStorage(Voices.onKey) private var knowsVoices = true
    @State private var removing = false
    @State private var macInReach = false
    @State private var room: String?

    private var connected: String {
        let names = [recorder.isConnected ? recorder.name : nil, macInReach ? MacLink.shared.paired?.name : nil].compactMap { $0 }
        return names.count == 2 ? tr("\(names.count) connected") : names.first ?? tr("None connected")
    }

    private var voices: String {
        let names = [Voices.shared.me.map { _ in Voices.myName }].compactMap { $0 } + Voices.shared.others.map(\.name)
        return !knowsVoices ? tr("Off") : names.isEmpty ? tr("No voices yet") : names.formatted(.list(type: .and, width: .narrow).locale(AppLanguage.current.locale))
    }

    var body: some View {
        SettingsForm(Text("Settings")) {
            group {
                HStack(spacing: 12) {
                    NavigationLink(value: SettingsPage.profile) { ProfileCard() }
                    NavigationLink(value: SettingsPage.devices) { DeviceTile(model: recorder.model, color: recorder.color, battery: recorder.isConnected ? recorder.battery : nil) }
                        .accessibilityLabel("Devices").accessibilityValue(connected)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            // What the app is about comes first and is the largest. Everything set once and forgotten is a quiet row below.
            group("Notes") {
                NavigationLink(value: SettingsPage.transcription) {
                    HomeCard {
                        HStack(spacing: 14) {
                            SolidIcon(name: "waveform", size: 46)
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Transcription and AI").font(.title3.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.75)
                                Text(Work.speech.summary(models)).font(.subheadline).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.85)
                            }
                            Spacer(minLength: 0)
                            if let logo { LogoTile(image: logo) }
                            CardChevron()
                        }
                        .padding(.vertical, 4)
                    }
                }
                TilePair { tile("Voices", "person.wave.2", Text(voices), .voices) } other: { tile("Storage", "internaldrive", Text(room ?? " "), .storage) }
            }
            SettingsSection("App") {
                row("Appearance", "circle.lefthalf.filled", Text(theme.label), .appearance)
                row("Language", "globe", Text(AppLanguage.current.name), .language)
                row("Notifications", "bell", Text(notifications.isAllowed ? tr("On") : tr("Off")), .notifications)
                row("Lock Screen and Dynamic Island", "platter.filled.top.iphone", nil, .activity)
                row("Permissions", "hand.raised", nil, .permissions)
            }
            SettingsSection("More") {
                PageLink(value: SettingsPage.credits) { more("Credits", "heart") }
                Button { finishedOnboarding = false } label: { more("Show introduction", "sparkles.rectangle.stack") }.choiceRow()
                if !samples.isEmpty { Button(role: .destructive) { removing = true } label: { more("Remove sample notes", "trash") } }
            }
        }
        .task { macInReach = await MacLink.shared.isReachable() }
        .task {
            let values = try? AppFolder.url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            if let free = values?.volumeAvailableCapacityForImportantUsage { room = tr("\(free.asRoundSize) free") }
        }
        .confirmationDialog("Remove all sample notes?", isPresented: $removing, titleVisibility: .visible) {
            Button("Remove", role: .destructive) {
                for sample in samples {
                    try? FileManager.default.removeItem(at: sample.fileURL)
                    context.delete(sample)
                }
                try? context.save()
            }
        } message: { Text("Your own recordings stay.") }
    }

    // MARK: Parts

    /// The logo of what transcribes now.
    private var logo: String? {
        switch Work.speech.place {
        case .api: Work.speech.service?.logo
        case .device: models.usable?.logo
        case .mac: nil
        }
    }

    /// A row with what is set now at its end.
    private func row(_ title: LocalizedStringKey, _ icon: String, _ value: Text?, _ page: SettingsPage) -> some View {
        PageLink(value: page) {
            HStack(spacing: 14) {
                CardIcon(icon)
                Text(title).lineLimit(1).minimumScaleFactor(0.75)
                Spacer(minLength: 0)
                if let value { value.foregroundStyle(.secondary).lineLimit(1).layoutPriority(1) }
            }
        }
    }

    private func more(_ title: LocalizedStringKey, _ icon: String) -> some View { HStack(spacing: 14) { CardIcon(icon); Text(title).lineLimit(1).minimumScaleFactor(0.75) } }

    /// The first group needs no name.
    private func group(_ title: LocalizedStringKey? = nil, @ViewBuilder cards: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if let title { SectionTitle { Text(title) } }
            cards()
        }
        .buttonStyle(CardButtonStyle())
    }

    private func tile(_ title: LocalizedStringKey, _ icon: String, _ value: Text, _ page: SettingsPage) -> some View { NavigationLink(value: page) { SettingsTile(title, icon, value) } }
}

/// The recorder and how full it is. Without a connection it is faint and has no number.
private struct DeviceTile: View {
    let model: RecorderModel, color: String, battery: Int?

    var body: some View {
        VStack(spacing: 6) {
            RecorderPhoto(model: model, color: color).frame(height: battery == nil ? 56 : 44).opacity(battery == nil ? 0.5 : 1)
            if let battery { BatteryLevel(level: battery).font(.footnote.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7) }
        }
        .padding(8).frame(width: 92).frame(minHeight: 92, maxHeight: .infinity).cardSurface().contentShape(.rect(cornerRadius: 26))
    }
}

struct AppearanceSettings: View {
    @AppStorage("theme") private var theme = Theme.system
    @AppStorage(WeekdayNames.key) private var weekdays = WeekdayNames.letter
    @AppStorage(Haptics.key) private var haptics = true

    var body: some View {
        SettingsForm(Text("Appearance")) {
            HStack(spacing: 12) { ForEach(Theme.allCases, id: \.self, content: tile) }
            SettingsSection("Accent color") { AccentPicker() }
            SettingsSection { HomeIconPicker() } header: { Text("App icon") } footer: { Text("For dark, clear or tinted icons, hold an empty spot on the Home Screen, tap Edit and then Customize.") }
            SettingsSection("Calendar") { RowPicker("Days in the calendar", selection: $weekdays) { ForEach(WeekdayNames.allCases, id: \.self) { Text(verbatim: $0.example) } } }
            SettingsSection("Touch") { Toggle("Haptic feedback", isOn: $haptics).switchTint() }
        }
    }

    private func tile(_ item: Theme) -> some View {
        Button { theme = item } label: {
            VStack(spacing: 10) {
                Image(systemName: item == .system ? "circle.lefthalf.filled" : item == .light ? "sun.max" : "moon").font(.title2).frame(height: 28).accessibilityHidden(true)
                Text(item.label).font(.subheadline.weight(.medium)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .padding(.horizontal, 8).padding(.vertical, 16).frame(maxWidth: .infinity).cardSurface()
            .overlay { if theme == item { RoundedRectangle(cornerRadius: 26).strokeBorder(.tint, lineWidth: 2) } }
        }
        .buttonStyle(CardButtonStyle()).accessibilityAddTraits(theme == item ? .isSelected : [])
    }
}

/// Everything the app works with: what is connected first, then what isn't.
struct DeviceSettings: View {
    @Environment(Recorder.self) private var recorder
    @State private var macInReach: Bool?
    @State private var adding = false
    private var mac: Pairing? { MacLink.shared.paired }
    private var knowsRecorder: Bool { recorder.isConnected || recorder.isPaired }

    var body: some View {
        let macIsHere = mac != nil && macInReach == true
        SettingsForm(Text("Devices")) {
            SettingsSection {
                if recorder.isConnected { recorderRow }
                if macIsHere { macRow }
                if !recorder.isConnected, !macIsHere { Text("No device is connected.").foregroundStyle(.secondary) }
            }
            if knowsRecorder && !recorder.isConnected || mac != nil && !macIsHere {
                SettingsSection {
                    if knowsRecorder, !recorder.isConnected {
                        recorderRow
                        Button { recorder.connect() } label: { if recorder.state == .connecting { HStack { Text("Connecting"); Spacer(); ProgressView() } } else { Text("Connect") } }.disabled(recorder.state == .connecting)
                    }
                    if mac != nil, !macIsHere { macRow }
                } header: { Text("Not connected") } footer: { if let error = recorder.error { Text(error).foregroundStyle(.red) } }
            }
            SettingsSection {
                Button("Add recorder") { adding = true }
                if mac == nil { PageLink(value: SettingsPage.mac) { Text("Connect a Mac") } }
            } footer: { if mac == nil { Text("Your Mac can transcribe recordings and write notes for this iPhone.") } }
        }
        .task(id: mac) { macInReach = nil; macInReach = await MacLink.shared.isReachable() }
        .refreshable { await recorder.refresh(); macInReach = await MacLink.shared.isReachable() }
        .sheet(isPresented: $adding) { AddDeviceSheet() }
    }

    private var recorderRow: some View {
        PageLink(value: SettingsPage.recorder) {
            HStack(spacing: 14) {
                RecorderPhoto(model: recorder.model, color: recorder.color).frame(width: 44, height: 44).opacity(recorder.isConnected ? 1 : 0.5)
                VStack(alignment: .leading, spacing: 2) {
                    Text(recorder.name)
                    if recorder.isConnected { Text("Battery \(recorder.battery)%, \(recorder.files.count) recordings").font(.footnote).foregroundStyle(.secondary).monospacedDigit() }
                    else { Text("Recorder").font(.footnote).foregroundStyle(.secondary) }
                }
            }
        }
    }

    private var macRow: some View {
        PageLink(value: SettingsPage.mac) {
            HStack(spacing: 14) {
                Image(systemName: "laptopcomputer").font(.title2).frame(width: 44, height: 44).opacity(macInReach == true ? 1 : 0.5)
                VStack(alignment: .leading, spacing: 2) {
                    Text(mac?.name ?? "Mac")
                    if macInReach == nil { Text("Checking").font(.footnote).foregroundStyle(.secondary) } else { Text("Transcribes and writes for this iPhone").font(.footnote).foregroundStyle(.secondary) }
                }
            }
        }
    }
}

struct RecorderSettings: View {
    @Environment(Recorder.self) private var recorder
    @Environment(\.openURL) private var openURL
    @Query private var everything: [Recording]
    @State private var renaming = false
    @State private var name = ""

    var body: some View {
        SettingsForm(Text(recorder.name)) {
            SettingsSection {
                VStack(spacing: 14) {
                    RecorderPhoto(model: recorder.model, color: recorder.color).frame(height: 150).padding(.top, 8)
                }
                .frame(maxWidth: .infinity)
                Button(recorder.isConnected ? tr("Disconnect") : recorder.state == .connecting ? tr("Connecting") : tr("Connect")) { recorder.toggleConnection() }.disabled(recorder.isBusy)
            } footer: { Text(recorder.error ?? (recorder.state == .connecting ? recorder.status : Recorder.isDemo ? tr("This is a demo recorder, because the simulator has no Bluetooth.") : tr("Close the Plaud app first. Only one app can be connected."))) }
            SettingsSection {
                @Bindable var recorder = recorder
                Toggle("Connect automatically", isOn: $recorder.connectsAutomatically).switchTint()
                Toggle("Copy new recordings", isOn: $recorder.copiesAutomatically).switchTint()
            } footer: { Text("Turn off Connect automatically to use the recorder with the Plaud app. Recordings are copied by themselves while the app is open, and when the recorder connects.") }
            if recorder.hasRival { SettingsSection { Label(Recorder.rivalAdvice, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) } }
            SettingsSection { PageLink(value: SettingsPage.recorderFiles) { LabeledContent("On recorder") { if recorder.isConnected { Text("\(recorder.files.count)") } } } }
            AfterCopying()
            if recorder.isConnected, let info = recorder.info {
                SettingsSection("Device") {
                    Button { name = recorder.name; renaming = true } label: { LabeledContent("Name", value: recorder.name) }.choiceRow()
                    LabeledContent("Battery") { HStack { BatteryBar(level: info.battery); if info.charging { Text("\(info.battery)%, charging") } else { Text("\(info.battery)%") } } }
                    LabeledContent("Storage", value: tr("\(Int64(info.totalBytes - min(info.freeBytes, info.totalBytes)).formatted(.byteCount(style: .file))) of \(Int64(info.totalBytes).formatted(.byteCount(style: .file)))"))
                    LabeledContent("Serial number", value: info.serial)
                    LabeledContent("Firmware", value: info.firmware.isEmpty ? tr("Not reported") : info.firmware)
                }
                if let mode = info.batteryMode {
                    SettingsSection {
                        RowPicker("Mode", selection: Binding(get: { mode }, set: { recorder.setBatteryMode($0) })) {
                            ForEach(RecorderSetting.batteryModes, id: \.value) { Text($0.name).tag($0.value) }
                        }
                    } footer: { Text("Enhance picks up voices from 5 meters. Endurance reaches 3 meters and lasts longer. Adaptive switches to Endurance below 20%.") }
                }
                SettingsSection {
                    LabeledContent("Now", value: recorder.live.map { $0.isPaused ? tr("Paused") : tr("Recording") } ?? tr("Not recording"))
                    LabeledContent("Ambient recording level", value: info.ambientLevel.map { "\($0)" } ?? tr("Not reported"))
                    LabeledContent("Call recording level", value: info.callLevel.map { "\($0)" } ?? tr("Not reported"))
                } header: { Text("Recording mode") } footer: { if recorder.model == .notepro { Text("Note Pro switches between ambient and call recording by itself.") } }
                SettingsSection {
                    LabeledContent("Bluetooth", value: tr("In use"))
                    if info.hasWiFi {
                        Button(recorder.fast == nil ? tr("Copy over Wi-Fi") : tr("Copying over Wi-Fi")) { Task { await recorder.syncFast() } }
                            .disabled(recorder.fast != nil || recorder.live != nil || recorder.pending(everything).isEmpty)
                    } else { LabeledContent("Fast transfer", value: tr("Not reported")) }
                } header: { Text("Transfer to app") } footer: { if info.hasWiFi { Text("Copies new recordings much faster. Your iPhone joins the recorder's own Wi-Fi and has no other Wi-Fi meanwhile.") } }
                if let on = info.findMy {
                    SettingsSection {
                        Toggle("Find My", isOn: Binding(get: { on }, set: { recorder.setFindMy($0) })).switchTint()
                        Button("Open Find My") { openURL(URL(string: "findmy://")!) }
                    } footer: { Text("Turn this on and keep the recorder nearby. Then open Find My, choose Items, tap + and Add Other Item. To take the recorder out again, remove it in Find My first.") }
                }
                if let time = info.autoPowerOff {
                    SettingsSection {
                        RowPicker("Turn off automatically", selection: Binding(get: { time }, set: { recorder.setAutoPowerOff($0) })) {
                            ForEach(RecorderSetting.powerOffTimes, id: \.value) { Text($0.name).tag($0.value) }
                        }
                    }
                }
            }
            if !Recorder.isDemo {
                SettingsSection {
                    ShareLink("Share connection log", item: PlaudLog.url)
                    if recorder.isSignedIn { Button("Sign out of Plaud", role: .destructive) { recorder.signOut() }.disabled(recorder.isBusy) }
                }
            }
        }
        .disabled(recorder.isSaving)
        .refreshable { await recorder.refresh() }
        .alert("Rename recorder", isPresented: $renaming) {
            TextField("Name", text: $name)
            Button("Save") { recorder.rename(name) }
            Button("Cancel", role: .cancel) {}
        }
    }
}

struct NotificationSettings: View {
    @Environment(Notifications.self) private var notifications
    @Environment(\.modelContext) private var context
    @Environment(\.openURL) private var openURL

    var body: some View {
        @Bindable var notifications = notifications
        SettingsForm(Text("Notifications")) {
            if !notifications.isAllowed {
                SettingsSection {
                    Button(notifications.status == .denied ? tr("Open the Settings app") : tr("Allow notifications")) {
                        if notifications.status == .denied { openURL(URL(string: UIApplication.openNotificationSettingsURLString)!) } else { Task { await notifications.ask() } }
                    }
                } footer: { Text("Notifications are off, so you won't get any of these.") }
            }
            SettingsSection {
                Toggle("Open tasks", isOn: $notifications.remindsTasks).switchTint()
                if notifications.remindsTasks {
                    RowPicker("Time", selection: $notifications.hour) {
                        ForEach(6..<23, id: \.self) { hour in Text(Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: .now) ?? .now, format: .inApp.hour().minute()).tag(hour) }
                    }
                }
            } footer: { Text("A task you haven't ticked off is brought up after one day, then after three and seven days.") }
            SettingsSection { Toggle("Finished notes", isOn: $notifications.announcesNotes).switchTint() } footer: { Text("Tells you when a transcript and summary are done while you are in another app.") }
        }
        .task { await notifications.readStatus() }
        .onChange(of: [notifications.hour, notifications.remindsTasks ? 1 : 0, notifications.isAllowed ? 1 : 0]) { Task { await notifications.planReminders(context) } }
    }
}
