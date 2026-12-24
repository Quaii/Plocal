import SwiftUI

/// The introduction. Every page shows a piece of the app as it really looks.
struct OnboardingView: View {
    private enum Step: Int, CaseIterable { case welcome, choose, record, access, connect, model, about }

    let finish: () -> Void
    @Environment(Recorder.self) private var recorder
    @Environment(SpeechModels.self) private var models
    @Environment(Notifications.self) private var notifications
    @Environment(\.scenePhase) private var phase
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var permissions = Permissions()
    @AppStorage("name") private var name = ""
    @AppStorage("role") private var role = ""
    @AppStorage("industry") private var industry = ""
    @AppStorage("style") private var style = "Short"
    @AppStorage("language") private var language = NoteLanguage.same
    /// Kept, because iOS closes the app when a permission is changed in the Settings app.
    @AppStorage("introductionStep") private var step = Step.welcome
    /// The permission iOS is asking for now.
    @State private var asking: Permission?
    /// The permission the user turned down a moment ago.
    @State private var declined: Permission?
    @State private var isGoingThrough = false
    /// Which preview the permission page shows while nothing is asked.
    @State private var preview = Permission.notifications
    private var hasBluetooth: Bool { permissions.bluetooth == .allowed }

    var body: some View {
        // Your Mac and the providers have pages of their own.
        NavigationStack { introduction.toolbar(.hidden, for: .navigationBar) }
    }

    private var introduction: some View {
        VStack(spacing: 0) {
            topBar
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
                .id(step).transition(.rise)
            mainButton
        }
        .background { if step == .welcome { IntroPhoto().transition(.opacity) } }
        .background(Color.homePage.ignoresSafeArea())
        .animation(.fade, value: step)
        .onChange(of: phase) {
            guard phase == .active else { return }
            permissions.read()
            Task { await notifications.readStatus(); await askForAll() }
        }
        .task(id: step) {
            guard step == .access else { return }
            // Lets the user see the page before the first question covers it.
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            await notifications.readStatus()
            // Not part of this task, which ends when the page does.
            Task { await askForAll() }
        }
        // A recorder that was set up before connects by itself now.
        .onChange(of: hasBluetooth) { if hasBluetooth { Task { await recorder.activate() } } }
        .alert("Really leave it off?", isPresented: Binding(get: { declined != nil }, set: { if !$0 { declined = nil } }), presenting: declined) { item in
            Button("Open the Settings app") { openSettings() }
            Button("Leave it off", role: .cancel) { permissions.leaveOff(item); Task { await askForAll() } }
        } message: { Text($0.loss) }
    }

    // MARK: Permissions

    /// Brings up one permission after the other. A refusal stops here until the user has answered the pop-up about it.
    private func askForAll() async {
        guard step == .access, phase == .active, !isGoingThrough, declined == nil else { return }
        isGoingThrough = true
        defer { isGoingThrough = false; withAnimation(.fade) { asking = nil } }
        for item in Permission.allCases where permissions.isPending(item, notifications) {
            guard step == .access else { return }
            withAnimation(.fade) { asking = item }
            try? await Task.sleep(for: .milliseconds(700))
            // iOS never says whether the local network was allowed later, so that one is looked up again.
            if item == .network || permissions.answer(item, notifications) == .open { await permissions.ask(item, notifications) }
            if permissions.answer(item, notifications) == .denied, permissions.isPending(item, notifications) {
                try? await Task.sleep(for: .milliseconds(350))
                declined = item
                return
            }
        }
    }

    private func openSettings() { openURL(URL(string: UIApplication.openSettingsURLString)!) }

    // MARK: Pages

    @ViewBuilder private var content: some View {
        switch step {
        case .welcome:
            page(tr("Your recordings, on your iPhone"),
                 tr("Copy them from your recorder, read what was said, and ask questions about it. Your notes stay on this iPhone.")) {
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    TranscriptPreview().floatsIn(after: 0.3)
                }
                .padding(.bottom, 14)
            }
        case .choose:
            fitting {
                heading(tr("Which recorder do you have?"), tr("Swipe to yours. Once it is connected, its serial number tells the app the color."))
                RecorderCarousel().frame(minHeight: 340).padding(.horizontal, -20)
            }
        case .record:
            page(tr("Hold to record"), tr("Press and hold the button until it vibrates once. To stop, hold it again until it vibrates twice.")) {
                HoldVideo(model: recorder.model).frame(minHeight: 240)
            }
        case .access:
            fitting {
                let current = asking ?? declined
                PermissionPreview(item: current ?? preview).frame(height: 104)
                Spacer(minLength: 0)
                if let current { heading(current.title, current.reason).id(current).transition(.swap) }
                else { heading(tr("Allow what the app needs"), tr("Bluetooth is required, because everything comes from your recorder. The rest is up to you.")).transition(.opacity) }
                SettingsSection { PermissionRows(permissions: permissions, asking: asking, isShort: true) }
            }
            .task(id: isGoingThrough) {
                // Shows what each one is good for, over and over.
                while !isGoingThrough {
                    do { try await Task.sleep(for: .seconds(2.6)) } catch { return }
                    let all = Permission.allCases
                    withAnimation(.fade) { preview = all[(all.firstIndex(of: preview)! + 1) % all.count] }
                }
            }
        case .connect:
            page(recorder.isConnected ? tr("Your recorder is connected") : recorder.state == .connecting ? tr("Connecting to your recorder") : tr("Connect your recorder"),
                 recorder.error ?? (recorder.state == .connecting ? recorder.status : Recorder.isDemo ? tr("The simulator has no Bluetooth, so this is a demo recorder.") : recorder.isConnected ? tr("New recordings are copied by themselves from now on.") : tr("Keep it nearby. If you have the Plaud app, turn off Bluetooth for it in the Settings app, because both would compete for the recorder. You sign in to Plaud once, to get the key to your recorder."))) { recorderStatus }
        case .model:
            scrolling {
                heading(tr("Get a speech model"), tr("It turns recordings into text. One is enough, and telling speakers apart comes with it. Go on while it downloads."))
                SettingsSection { ForEach(SpeechModel.offered) { SpeechModelRow(model: $0) }; SpeechModelRow(model: .separation); SpeechModelRow(model: .speakers) } header: { Text("On this iPhone") } footer: { if let error = models.error { Text(error) } }
                TranscribeElsewhere()
            }
        case .about: aboutYou
        }
    }

    private var recorderStatus: some View {
        VStack(spacing: 18) {
            ZStack {
                RecorderWaves(isSearching: recorder.state == .connecting).frame(width: 400, height: 400)
                RecorderPhoto(model: recorder.model, color: recorder.color).frame(maxHeight: 220).opacity(recorder.isConnected ? 1 : 0.6).scaleEffect(recorder.isConnected ? 1 : 0.92)
                    .shadow(color: .black.opacity(0.25), radius: 22, y: 14)
                    .phaseAnimator([0.0, 1.0]) { photo, phase in photo.offset(y: reduceMotion ? 0 : phase * 10 - 5) } animation: { _ in .easeInOut(duration: 2.6) }
            }
            .frame(maxWidth: 330, minHeight: 230, maxHeight: 330)
            if recorder.isConnected {
                HStack(spacing: 12) {
                    HStack(spacing: -1) { BatteryBar(level: recorder.battery, height: 24); AppIcon(recorder.model.glyph, size: 30) }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(recorder.name).font(.headline)
                        Text("\(recorder.files.count) recordings").font(.footnote).foregroundStyle(.secondary)
                    }
                    Text("\(recorder.battery)%").font(.headline).monospacedDigit().padding(.leading, 14)
                }
                .padding(.leading, 16).padding(.trailing, 22).padding(.vertical, 9).glass(in: .capsule).transition(.unfold(from: .center))
            }
        }
        .animation(.move, value: recorder.isConnected)
    }

    private var aboutYou: some View {
        scrolling {
            ProfilePhotoButton().frame(maxWidth: .infinity)
            heading(tr("About you"), tr("Ask uses this to write better answers. You can leave it empty and change it later in Settings."))
            SettingsSection {
                TextField("Name", text: $name).startsLikeText().textContentType(.name)
                TextField("Job", text: $role).startsLikeText().textContentType(.jobTitle)
                TextField("Industry", text: $industry).startsLikeText()
            }
            SettingsSection("Accent color") { AccentPicker() }
            SettingsSection {
                AnswerLength(style: $style)
                NoteLanguagePicker(language: $language)
            }
        }
        .scrollDismissesKeyboard(.interactively)
    }

    // MARK: Around the pages

    private func move(_ offset: Int) { if let next = Step(rawValue: step.rawValue + offset) { step = next } }
    private func end() { step = .welcome; finish() }
    /// Nothing works without Bluetooth, so that page comes even when the rest is skipped.
    private func skip() { if hasBluetooth { end() } else { step = .access } }
    private var canSkip: Bool { [.record, .connect, .model].contains(step) }

    private var topBar: some View {
        HStack {
            if step != .welcome { Button { move(-1) } label: { GlassIcon(icon: .back) }.accessibilityLabel("Back") }
            Spacer()
            if canSkip { Button("Skip", action: skip).fontWeight(.medium).frame(minWidth: 44, minHeight: 44).contentShape(.rect) }
        }
        .overlay { if step != .welcome { IntroProgress(page: step.rawValue, count: Step.allCases.count) } }
        .buttonStyle(.plain).frame(height: 44).padding(.horizontal, 20).padding(.top, 8)
    }

    private var mainLabel: String {
        switch step {
        case .access where !hasBluetooth && !isGoingThrough: permissions.bluetooth == .denied ? tr("Open the Settings app") : tr("Allow access")
        case .connect where recorder.state == .connecting: tr("Connecting")
        case .connect where !recorder.isConnected: tr("Connect")
        case .about: tr("Open my notes")
        default: tr("Continue")
        }
    }

    private func mainAction() {
        switch step {
        case .access where !hasBluetooth: if permissions.bluetooth == .denied { openSettings() } else { Task { await askForAll() } }
        case .connect where !recorder.isConnected: recorder.connect()
        case .about: end()
        default: move(1)
        }
    }

    private var mainButton: some View {
        Button(action: mainAction) {
            Text(mainLabel)
                .font(.headline).onAccent().frame(maxWidth: .infinity).frame(height: 56)
                .background(.tint, in: .capsule).contentShape(.capsule)
        }
        .buttonStyle(.plain).disabled(step == .connect && recorder.state == .connecting || step == .access && isGoingThrough)
        .opacity(step == .access && isGoingThrough ? 0.4 : 1)
        .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 12)
    }

    private func page<Art: View>(_ title: String, _ text: String, @ViewBuilder art: () -> Art) -> some View {
        let picture = art()
        return ViewThatFits(in: .vertical) {
            VStack(alignment: .leading, spacing: 12) {
                picture.frame(maxWidth: .infinity, maxHeight: .infinity)
                heading(title, text)
            }
            // With very large text there is no room for the picture.
            ScrollView { heading(title, text) }
        }
        .padding(.horizontal, 24).padding(.bottom, 20)
    }

    /// A page that fills the screen and only scrolls when it doesn't fit, for example with large text.
    private func fitting<Page: View>(@ViewBuilder _ page: () -> Page) -> some View {
        let page = page()
        return ViewThatFits(in: .vertical) {
            VStack(alignment: .leading, spacing: 20) { page }.padding(.horizontal, 20).padding(.top, 14).padding(.bottom, 10).cardRows()
            scrolling { page }
        }
    }

    private func scrolling<Page: View>(@ViewBuilder _ page: () -> Page) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24, content: page).padding(.horizontal, 20).padding(.vertical, 18).cardRows()
        }
        // Rows fade out below the bar and above the button.
        .mask { VStack(spacing: 0) {
            LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 16)
            Color.black
            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 16)
        } }
    }

    private func heading(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            // Always one line, a little smaller where the words are long.
            Text(title).font(.title.bold()).lineLimit(1).minimumScaleFactor(0.6).accessibilityAddTraits(.isHeader)
            Text(text).font(.body).foregroundStyle(Color.primary.opacity(0.68))
        }
        .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4)
    }
}
