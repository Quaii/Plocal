import SwiftUI

enum ThisDevice {
    #if os(macOS)
    static let name = "Mac", symbol = "laptopcomputer"
    #else
    static let name = "iPhone", symbol = "iphone"
    #endif
    /// Apple's number for the kind of iPhone, 14 for iPhone 13. Nil on a Mac and in the simulator.
    static let generation: Int? = {
        #if os(iOS) && !targetEnvironment(simulator)
        var system = utsname()
        uname(&system)
        let machine = withUnsafeBytes(of: &system.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return machine.hasPrefix("iPhone") ? Int(machine.dropFirst(6).prefix { $0.isNumber }) : nil
        #else
        return nil
        #endif
    }()
}

extension Work {
    /// What does this work now, in a few words.
    @MainActor func summary(_ models: SpeechModels) -> String {
        switch place {
        case .api: service?.name ?? tr("Not set up")
        case .mac: MacPlace.name ?? tr("My Mac")
        case .device: self == .speech ? models.usable?.name ?? tr("No model yet") : Assistant.isOffered ? "Apple Intelligence" : tr("Not set up")
        }
    }
}

/// The paired Mac, as seen from the iPhone.
@MainActor enum MacPlace {
    static var name: String? {
        #if os(iOS)
        MacLink.shared.paired?.name
        #else
        nil
        #endif
    }
}

struct TranscriptionSettings: View {
    @Environment(NoteProcessor.self) private var processor
    @Environment(SpeechModels.self) private var models
    @AppStorage(Place.speechKey) private var speech = Place.device
    @AppStorage(Place.writingKey) private var writing = Place.device
    @AppStorage(Work.speech.serviceKey) private var speechService = ""
    @AppStorage(Work.writing.serviceKey) private var writingService = ""
    @AppStorage(SpokenLanguages.key) private var spoken = ""

    var body: some View {
        @Bindable var processor = processor
        #if os(iOS)
        SettingsForm(Text("Transcription and AI")) {
            VStack(spacing: 12) {
                PlainLink { WorkSettings(work: .speech) } label: { WorkCard(work: .speech) }
                PlainLink { WorkSettings(work: .writing) } label: { WorkCard(work: .writing) }
                TilePair {
                    PlainLink { SpokenLanguageSettings() } label: { SettingsTile("Languages", "character.bubble", Text(SpokenLanguages.summary(spoken.split(separator: ",").map(String.init)))) }
                } other: {
                    PlainLink { TemplateSettings() } label: { SettingsTile("Note template", "doc.text", Text(Templates.shared.template(nil).label)) }
                }
                HStack(spacing: 14) {
                    CardIcon("wand.and.stars")
                    Toggle(isOn: $processor.automatic) { CardWords(title: Text("Process new recordings"), detail: Text("As soon as they arrive")) }.switchTint()
                }
                .padding(18).cardSurface()
            }
            PageNote(privacy, icon: leaves ? "arrow.up.forward" : "lock.fill")
        }
        #else
        SettingsForm(Text("Transcription and AI")) {
            SettingsSection {
                PageLink { WorkSettings(work: .speech) } label: { LabeledContent("Transcribe with") { inUse(.speech) } }
                PageLink { WorkSettings(work: .writing) } label: { LabeledContent("Write notes with") { inUse(.writing) } }
            } footer: { Text(privacy) }
            SettingsSection {
                PageLink { SpokenLanguageSettings() } label: { LabeledContent("Spoken languages", value: SpokenLanguages.summary(spoken.split(separator: ",").map(String.init))) }
                PageLink { TemplateSettings() } label: { LabeledContent("Note template", value: Templates.shared.template(nil).label) }
            }
            SettingsSection { Toggle("Process new recordings", isOn: $processor.automatic).switchTint() } footer: { Text("Writes the transcript, title, summary and tasks as soon as a recording arrives.") }
        }
        #endif
    }

    private func inUse(_ work: Work) -> some View {
        HStack(spacing: 8) {
            if let service = work.service { ProviderLogo(service: service, size: 24) }
            Text(work.summary(models))
        }
    }

    /// Something is sent to a provider.
    private var leaves: Bool { speech == .api && Work.speech.service != nil || writing == .api && Work.writing.service != nil || ModelCatalog.shared.ownService != nil }

    private var privacy: String {
        let own = ModelCatalog.shared.ownService.map { " " + tr("Questions in Ask go to \($0.name).") } ?? ""
        let names = [(speech, Work.speech), (writing, .writing)].compactMap { $0.0 == .api ? $0.1.service?.name : nil }
        if names.count == 2, names[0] != names[1] { return tr("Recordings are sent to \(names[0]), transcripts and questions to \(names[1]).") + own }
        if speech == .api, let name = names.first { return tr("Recordings are sent to \(name).") + own }
        if let name = names.first { return tr("Transcripts and questions are sent to \(name). The sound stays with you.") + own }
        return (speech == .mac || writing == .mac ? tr("Your Mac does the work, the way it is set up there.") : tr("Everything stays on this \(ThisDevice.name).")) + own
    }
}

#if os(iOS)
/// A link whose card already shows that it can be opened.
private struct PlainLink<Destination: View, Label: View>: View {
    @ViewBuilder let destination: () -> Destination
    @ViewBuilder let label: () -> Label
    var body: some View { NavigationLink(destination: destination, label: label).buttonStyle(CardButtonStyle()) }
}

/// What does one kind of work now, large enough to be seen at a glance.
private struct WorkCard: View {
    let work: Work
    @Environment(SpeechModels.self) private var models

    /// The model that is on its way, while there is none to work with.
    private var coming: SpeechModel? { work == .speech && work.place == .device && models.usable == nil ? SpeechModel.transcription.first { models.states[$0] != .absent } : nil }
    private var needsModel: Bool { work == .speech && work.place == .device && models.usable == nil && coming == nil }
    private var isMissing: Bool { work == .writing && work.place == .device && !Assistant.isAvailable }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                (work == .speech ? Text("Transcribe with") : Text("Write notes with")).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 0)
                CardChevron()
            }
            HStack(spacing: 14) {
                logo
                VStack(alignment: .leading, spacing: 2) {
                    Text(coming?.name ?? work.summary(models)).font(.title3.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
                    Text(detail).font(.subheadline).foregroundStyle(isMissing ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary)).lineLimit(1).minimumScaleFactor(0.8)
                }
            }
            if let coming { ModelProgress(model: coming) }
            if needsModel { Text("Choose a model").font(.headline).onAccent().frame(maxWidth: .infinity).frame(height: 46).background(.tint, in: .capsule) }
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading).cardSurface().contentShape(.rect(cornerRadius: 26))
    }

    @ViewBuilder private var logo: some View {
        switch work.place {
        case .api: if let service = work.service { ProviderLogo(service: service, size: 50) } else { SolidIcon(name: "key", size: 50) }
        case .mac: SolidIcon(name: "laptopcomputer", size: 50)
        case .device:
            if work == .writing { SolidIcon(name: Assistant.isOffered ? "sparkles" : "key", size: 50) }
            else if let model = models.usable ?? coming { LogoTile(image: model.logo, size: 50) }
            else { SolidIcon(name: "waveform", size: 50) }
        }
    }

    private var detail: String {
        if isMissing { return Assistant.isOffered ? tr("Not available on this iPhone") : tr("Choose a provider or your Mac") }
        switch work.place {
        case .api: return Account.active(work).map { work == .speech ? $0.speechModel : $0.textModel } ?? ""
        case .mac: return tr("Over your own network")
        case .device: return needsModel ? tr("Free and private") : tr("On this iPhone")
        }
    }
}
#endif

/// Where one kind of work is done: on this device, on the user's Mac or by a provider.
struct WorkSettings: View {
    let work: Work
    @Environment(SpeechModels.self) private var models
    /// The providers the user has set up.
    private var connected: Set<Service> { Choices.shared.connected }
    #if os(iOS)
    /// The place whose choices the user has opened. Providers can be looked at before one is used.
    @State private var opened: Place?
    private var shown: Place { opened ?? (place == .device && !isOnDevice ? .api : place) }
    #endif
    // Never copied, because a copy could be older than the choice.
    private var place: Place { work.place }
    private var service: Service? { work.service }
    /// Writing on the device itself needs Apple Intelligence, which older devices don't have.
    private var isOnDevice: Bool { work == .speech || Assistant.isOffered }

    var body: some View {
        SettingsForm(work == .speech ? Text("Transcribe with") : Text("Write notes with")) {
            #if os(iOS)
            HStack(spacing: 10) {
                if isOnDevice { tile(tr("iPhone"), "iphone", .device) { use(.device) } }
                tile(tr("Mac"), "laptopcomputer", .mac) { if MacPlace.name != nil { use(.mac) } }
                tile(tr("Provider"), "key", .api) { if let known = Service(rawValue: UserDefaults.standard.string(forKey: work.serviceKey) ?? ""), connected.contains(known), known.can(work) { work.use(known); models.becameReady() } }
            }
            .haptic(.selection, trigger: shown)
            switch shown {
            case .device: if work == .speech { downloads } else { onDevice }
            case .mac: mac
            case .api: providers
            }
            #else
            if isOnDevice { SettingsSection {
                if work == .speech { choice(Text("This \(ThisDevice.name)"), Text("Free and private"), ThisDevice.symbol, ticked: place == .device) { use(.device) } }
                else { choice(Text("Apple Intelligence"), Text("Free and private"), "sparkles", ticked: place == .device) { use(.device) } }
            } footer: { if work == .writing, place == .device, !Assistant.isAvailable { Text(Assistant.help) } } }
            if work == .speech, place != .api { downloads }
            providers
            #endif
        }
        .onAppear {
            #if os(iOS)
            if place == .api { opened = nil }
            #endif
        }
    }

    @ViewBuilder private var downloads: some View {
        SettingsSection { ForEach(SpeechModel.offered) { SpeechModelRow(model: $0) } } header: { Text("Models on this \(ThisDevice.name)") } footer: { if let note = models.error ?? models.gap { Text(note) } }
        SettingsSection { SpeechModelRow(model: .separation); SpeechModelRow(model: .speakers) } header: { Text("Speakers") }
    }

    @ViewBuilder private var providers: some View {
        let all = Service.allCases.filter { $0.can(work) }
        SettingsSection { ForEach(all.filter(\.hasSignIn), content: row) } header: { Text("With your account") }
        SettingsSection { ForEach(all.filter { !$0.hasSignIn }, content: row) } header: { Text("With an API key") } footer: { Text("You pay the provider directly.") }
    }

    private func row(_ item: Service) -> some View {
        PageLink { AccountSettings(service: item) } label: {
            ChoiceLabel(title: Text(item.name), detail: detail(item), icon: ProviderLogo(service: item, size: 38), ticked: place == .api && service == item)
        }
    }

    #if os(iOS)
    @ViewBuilder private var onDevice: some View {
        SettingsSection {
            HStack(spacing: 14) { SolidIcon(name: "sparkles", size: 38); CardWords(title: Text("Apple Intelligence"), detail: Assistant.isAvailable ? Text("Free and private") : Text("Not available on this iPhone")) }
        } footer: { if !Assistant.isAvailable { Text(Assistant.help) } }
    }

    @ViewBuilder private var mac: some View {
        SettingsSection {
            PageLink { MacSettings() } label: { HStack(spacing: 14) { SolidIcon(name: "laptopcomputer", size: 38); CardWords(title: Text(MacPlace.name ?? tr("Connect your Mac")), detail: Text("Free, over your own network")) } }
        } footer: { if MacPlace.name != nil { Text("Without the Mac in reach, the iPhone does the work.") } }
    }

    /// The border shows what is on the page, the tick what is in use.
    private func tile(_ title: String, _ icon: String, _ item: Place, action: @escaping () -> Void) -> some View {
        Button { withAnimation(.move) { opened = item; action() } } label: {
            VStack(spacing: 10) {
                Image(systemName: icon).font(.title2).frame(height: 28).foregroundStyle(shown == item ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary)).accessibilityHidden(true)
                Text(title).font(.subheadline.weight(.medium)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .padding(.horizontal, 8).padding(.vertical, 16).frame(maxWidth: .infinity).cardSurface()
            .overlay { if shown == item { RoundedRectangle(cornerRadius: 26).strokeBorder(.tint, lineWidth: 2) } }
            .overlay(alignment: .topTrailing) { if place == item { Image(systemName: "checkmark.circle.fill").font(.subheadline).foregroundStyle(.tint).padding(10).accessibilityLabel("In use") } }
            .contentShape(.rect(cornerRadius: 26))
        }
        .buttonStyle(CardButtonStyle()).accessibilityAddTraits(shown == item ? .isSelected : [])
    }
    #endif

    private func detail(_ item: Service) -> Text? {
        if connected.contains(item) { return Text("Connected") }
        return item.shortNote(work).map { Text($0) }
    }

    private func use(_ new: Place) { work.use(new); if new != .api { models.becameReady() } }

    private func choice(_ title: Text, _ detail: Text, _ symbol: String, ticked: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) { ChoiceLabel(title: title, detail: detail, icon: SymbolTile(name: symbol), ticked: ticked).contentShape(.rect) }.choiceRow().accessibilityAddTraits(ticked ? .isSelected : [])
    }
}

/// A provider's logo on a white tile, because most logos are drawn for a white background.
struct ProviderLogo: View {
    let service: Service
    var size: CGFloat = 34

    var body: some View {
        Group {
            if service == .custom { LogoTile(symbol: "server.rack", size: size) } else { LogoTile(image: service.logo ?? "", size: size) }
        }
    }
}

struct LogoTile: View {
    var image = "", symbol = ""
    var size: CGFloat = 34
    /// This logo is a word, so it needs the width of the tile.
    private var part: CGFloat { image == "logo-groq" ? 0.86 : 0.62 }

    var body: some View {
        Group {
            if image.isEmpty { Image(systemName: symbol).font(.system(size: size * 0.42)).foregroundStyle(.black) }
            else { Image(image).resizable().scaledToFit().frame(width: size * part, height: size * part) }
        }
        .frame(width: size, height: size).background(.white).clipShape(.rect(cornerRadius: size * 0.26))
        .overlay { RoundedRectangle(cornerRadius: size * 0.26).strokeBorder(Color.primary.opacity(0.12)) }
        .accessibilityHidden(true)
    }
}

/// The same tile with a system icon.
struct SymbolTile: View {
    let name: String
    var body: some View { Image(systemName: name).font(.system(size: 16)).frame(width: 34, height: 34).background(Color.primary.opacity(0.08), in: .rect(cornerRadius: 9)).accessibilityHidden(true) }
}

private struct ChoiceLabel<Icon: View>: View {
    let title: Text, detail: Text?, icon: Icon, ticked: Bool

    var body: some View {
        HStack(spacing: 12) {
            icon
            VStack(alignment: .leading, spacing: 2) {
                title.lineLimit(1).minimumScaleFactor(0.75)
                if let detail { detail.font(.footnote).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.75) }
            }
            Spacer(minLength: 0)
            if ticked { Image(systemName: "checkmark").fontWeight(.semibold).accessibilityLabel("In use") }
        }
    }
}

#if os(iOS)
/// For the introduction: what can transcribe without a model on the iPhone.
struct TranscribeElsewhere: View {
    @AppStorage(Place.speechKey) private var place = Place.device
    @AppStorage(Work.speech.serviceKey) private var service = ""

    var body: some View {
        let provider = Work.speech.service
        SettingsSection("Without a download") {
            PageLink { MacSettings() } label: {
                ChoiceLabel(title: Text("My Mac"), detail: Text(MacPlace.name ?? tr("Free, over your own network")), icon: SymbolTile(name: "laptopcomputer"), ticked: place == .mac)
            }
            PageLink { ProviderList() } label: {
                ChoiceLabel(title: Text("A provider"), detail: Text(provider?.name ?? tr("With your own key")), icon: SymbolTile(name: "key"), ticked: place == .api && provider != nil)
            }
        }
        .lineLimit(1).minimumScaleFactor(0.75)
    }
}

private struct ProviderList: View {
    @State private var used: Service?

    var body: some View {
        SettingsForm(Text("Providers")) {
            SettingsSection {
                ForEach(Service.allCases.filter { $0.can(.speech) }) { item in
                    PageLink { AccountSettings(service: item) } label: { ChoiceLabel(title: Text(item.name), detail: item.shortNote(.speech).map { Text($0) }, icon: ProviderLogo(service: item), ticked: used == item) }
                }
            } footer: { Text("You pay the provider directly.") }
        }
        .onAppear { used = Work.speech.service }
    }
}
#endif

/// The key, model and use of one provider.
struct AccountSettings: View {
    let service: Service
    @Environment(SpeechModels.self) private var models
    @State private var account: Account
    @State private var saved: Account?
    @State private var working = false
    @State private var works: Bool?
    @State private var problem: String?
    /// What it is used for now, kept here so the switches move at once.
    @State private var uses: Set<Work>
    @State private var removing = false
    @State private var plan: ChatGPT.Session?
    @State private var grok: GrokPlan.Session?
    @State private var claude: Bool?

    init(service: Service) {
        self.service = service
        let known = Account.saved(service)
        _account = State(initialValue: known ?? Account(service))
        _saved = State(initialValue: known)
        _plan = State(initialValue: service == .chatgpt ? ChatGPT.session : nil)
        _grok = State(initialValue: service == .grok ? GrokPlan.session : nil)
        _uses = State(initialValue: Set([Work.speech, .writing].filter { $0.service == service }))
    }

    var body: some View {
        SettingsForm(Text(service.name)) {
            ProviderLogo(service: service, size: 72).frame(maxWidth: .infinity)
            if service == .chatgpt { planCard }
            #if os(macOS)
            if service == .claudecode { claudeCard }
            #endif
            if service == .grok { grokCard }
            if service.keyPage != nil && grok == nil || service == .custom {
            if service == .openrouter { signInButton(tr("Sign in with \(service.name)")) { account.key = try await OpenRouter.signIn(); check() } }
            SettingsSection {
                if service == .custom {
                    TextField("Address", text: $account.address).startsLikeText()
                        #if os(iOS)
                        .keyboardType(.URL)
                        #endif
                }
                SecureField("API key", text: $account.key).startsLikeText()
                if let page = service.keyPage { Link("Get a key from \(service.name)", destination: page) }
                Button { check() } label: { HStack { Text("Check"); Spacer(); if working { ProgressView().controlSize(.small) } else if works == true { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityLabel("It works") } } }
                    .disabled(working || !account.isUsable)
            } footer: {
                if let problem { Text(problem).foregroundStyle(.red) }
                else if works == true { Text("It works.") }
                else if service == .anthropic { Text("Max, Ultra and Team plans include monthly API credits. [Get them on claude.ai](https://claude.ai/settings/billing)") }
                else if service == .custom { Text("For example http://192.168.1.10:1234/v1. The key is optional and kept in this \(ThisDevice.name)'s Keychain.") }
                else { Text("The key stays on this \(ThisDevice.name).") }
            }
            }
            #if os(iOS)
            if service == .anthropic {
                SettingsSection { PageLink { MacSettings() } label: { Text("Connect a Mac") } } header: { Text("With your Claude plan") } footer: { Text("Claude plans only work in Anthropic's own programs. Plocal on your Mac can ask Claude Code there, and your iPhone lets the Mac write.") }
            }
            #endif
            if service == .chatgpt ? plan?.tokens != nil : service != .claudecode || claude == true {
            SettingsSection {
                if service.can(.speech) { use(.speech, Text("Use for transcription")) }
                if service.can(.writing) { use(.writing, Text("Use for notes and Ask")) }
            } footer: { if service.can(.speech) { Text(service.speechNote) } }
            SettingsSection {
                if service.can(.speech) { model(Text("Speech model"), .speech, $account.speechModel) }
                if service.can(.writing) { model(Text("Text model"), .writing, $account.textModel) }
            } header: { Text("Models") }
            }
            if service != .chatgpt, grok == nil, saved != nil { SettingsSection { Button("Remove this provider", role: .destructive) { removing = true } } }
        }
        #if os(iOS)
        .textInputAutocapitalization(.never)
        #endif
        .autocorrectionDisabled()
        .onChange(of: account) { works = nil; problem = nil }
        .task(id: account) { try? await Task.sleep(for: .seconds(1)); if !Task.isCancelled { save() } }
        .onDisappear(perform: save)
        .confirmationDialog("Remove this provider?", isPresented: $removing, titleVisibility: .visible) {
            Button("Remove", role: .destructive) { Account.remove(service); account = Account(service); saved = nil; uses = [] }
        } message: { if service == .claudecode { Text("Claude Code stays signed in.") } else { Text("The key is deleted from this \(ThisDevice.name).") } }
    }

    // MARK: Signing in

    @ViewBuilder private var planCard: some View {
        if plan?.tokens == nil {
            signInButton(tr("Continue with ChatGPT")) { try await connect() }
            SettingsSection {
                if let email = plan?.email { Button("Use another account") { attempt { try await connect(another: true) } }.disabled(working).accessibilityHint(email) }
            } footer: { if let problem { Text(problem).foregroundStyle(.red) } else { Text("Writes notes and answers with your ChatGPT plan. For transcription, OpenAI needs an API key.") } }
        } else {
            SettingsSection {
                LabeledContent("Account") { Text(plan?.email ?? "ChatGPT").lineLimit(1).minimumScaleFactor(0.7) }
                Link("Manage usage", destination: ChatGPT.usage)
                Button("Sign out", role: .destructive) { Account.remove(.chatgpt); plan?.tokens = nil; saved = nil; uses = [] }
            } footer: { if let problem { Text(problem).foregroundStyle(.red) } else { Text("You're using your ChatGPT plan.") } }
        }
    }

    @ViewBuilder private var grokCard: some View {
        if let grok {
            SettingsSection {
                LabeledContent("Account") { Text(grok.email ?? "Grok").lineLimit(1).minimumScaleFactor(0.7) }
                Button("Sign out", role: .destructive) {
                    self.grok = nil
                    // A key that was there before goes on working.
                    if account.key.isEmpty { Account.remove(.grok); saved = nil; uses = [] } else { Task { await GrokPlan.shared.signOut() } }
                }
            } footer: { if let problem { Text(problem).foregroundStyle(.red) } else { Text("You're using your Grok plan.") } }
        } else {
            signInButton(tr("Sign in with \(service.name)")) { try await GrokPlan.shared.signIn(); grok = GrokPlan.session; try await begin() }
            Text("Uses your SuperGrok or X Premium plan. xAI's page may call the app Grok Build.")
                #if os(iOS)
                .font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 6).padding(.top, -15).fixedSize(horizontal: false, vertical: true)
                #endif
        }
    }

    #if os(macOS)
    @ViewBuilder private var claudeCard: some View {
        SettingsSection {
            if ClaudeCode.program == nil { Link("Get Claude Code", destination: ClaudeCode.site) }
            else if claude == false { Button { attempt { try await ClaudeCode.signIn(); claude = true; try await begin() } } label: { HStack { Text("Sign in with \("Claude")"); Spacer(); if working { ProgressView().controlSize(.small) } } }.disabled(working) }
            else if claude == true, saved == nil { Button("Use your Claude plan") { attempt { try await begin() } } }
            else if claude == true { Label("Signed in", systemImage: "checkmark.circle.fill") }
            else { ProgressView().controlSize(.small) }
        } footer: {
            if let problem { Text(problem).foregroundStyle(.red) }
            else { Text("Plocal asks Claude Code on this Mac, which uses your Claude plan. For your iPhone, choose the Mac for notes there.") }
        }
        .task { claude = await ClaudeCode.isSignedIn() }
    }
    #endif

    private func connect(another: Bool = false) async throws {
        try await ChatGPT.shared.signIn(another: another)
        plan = ChatGPT.session
        try await begin()
    }

    /// Right after signing in, notes are written with the plan.
    private func begin() async throws {
        let offered = (try? await account.writers()) ?? []
        if !offered.isEmpty { ModelCatalog.shared.remember(offered, from: service) }
        // The plan may not include the model the app would choose.
        if let first = offered.first, !offered.contains(where: { $0.id == account.textModel }) { account.textModel = first.id }
        try account.save()
        saved = account
        Work.writing.use(service); uses.insert(.writing)
        models.becameReady()
    }

    private func signInButton(_ title: String, _ work: @escaping () async throws -> Void) -> some View {
        #if os(iOS)
        // In OpenAI's look for this button: its logo and the words, black on white or the other way round.
        Button { attempt(work) } label: {
            HStack(spacing: 10) {
                if working { ProgressView().tint(Color(.systemBackground)) } else { Image(service.logo ?? "").renderingMode(.template).resizable().scaledToFit().frame(width: 20, height: 20).accessibilityHidden(true) }
                Text(title).font(.headline).lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(Color(.systemBackground)).padding(.horizontal, 16).frame(maxWidth: .infinity).frame(height: 52).background(Color.plain, in: .capsule).contentShape(.capsule)
        }
        .buttonStyle(CardButtonStyle()).disabled(working)
        #else
        Section { Button { attempt(work) } label: { HStack { Text(title); Spacer(); if working { ProgressView().controlSize(.small) } } }.disabled(working) }
        #endif
    }

    private func use(_ work: Work, _ title: Text) -> some View {
        Toggle(isOn: Binding(get: { uses.contains(work) }, set: { on in
            if on { save(); work.use(service); uses.insert(work); models.becameReady() } else { work.use(.device); uses.remove(work) }
        })) { title }
        .switchTint().disabled(!account.isUsable && !uses.contains(work))
    }

    private func model(_ title: Text, _ work: Work, _ name: Binding<String>) -> some View {
        PageLink { ModelChoices(title: title, account: account, work: work, name: name) } label: {
            LabeledContent {
                let known = work == .writing ? ModelCatalog.shared.title(of: .provider(service, name.wrappedValue)) : name.wrappedValue
                Text(known.isEmpty ? tr("Choose a model") : known).lineLimit(1).truncationMode(.middle)
            } label: { title }
        }
        .disabled(!account.isUsable && service.speechModels.isEmpty)
    }

    private func save() {
        account.key = account.key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard account != saved ?? Account(service) else { return }
        do { try account.save(); saved = account } catch { problem = error.localizedDescription }
    }

    private func attempt(_ work: @escaping () async throws -> Void) {
        save()
        working = true; problem = nil
        Task {
            // Whoever closes the sign-in page knows that nothing happened.
            do { try await work() } catch is CancellationError {} catch { problem = error.localizedDescription }
            working = false
        }
    }

    private func check() {
        attempt {
            works = nil
            try await account.check()
            works = true
            // Whoever sets one up without having anything else wants to use it.
            if service.can(.speech), Place.speech == .device, models.usable == nil { Work.speech.use(service); uses.insert(.speech); models.becameReady() }
            if service.can(.writing), Place.writing == .device, !Assistant.isAvailable { Work.writing.use(service); uses.insert(.writing); models.becameReady() }
        }
    }
}

/// The models of one provider, to pick one.
struct ModelChoices: View {
    let title: Text, account: Account, work: Work
    @Binding var name: String
    @Environment(\.dismiss) private var dismiss
    @State private var found: [OfferedModel] = []
    @State private var isLoading = false
    @State private var problem: String?
    @State private var query = ""
    @State private var own = ""
    /// A page with hundreds of rows would be slow, and nobody reads that far.
    private static let most = 60

    var body: some View {
        let matching = OfferedModel.matching(query, in: found)
        SettingsForm(title) {
            if found.count > 12 { SettingsSection { TextField("Search models", text: $query).startsLikeText().submitLabel(.done) } }
            SettingsSection {
                ForEach(matching.prefix(Self.most)) { model in
                    Button { name = model.id; dismiss() } label: {
                        HStack(spacing: 12) {
                            Text(model.title ?? model.id).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 0)
                            if model.id == name { Image(systemName: "checkmark").fontWeight(.semibold).accessibilityHidden(true) }
                        }
                        .contentShape(.rect)
                    }
                    .choiceRow().accessibilityAddTraits(model.id == name ? .isSelected : [])
                }
                if isLoading, found.isEmpty { HStack(spacing: 12) { ProgressView().controlSize(.small); Text("Loading the models").foregroundStyle(.secondary) } }
                if !found.isEmpty, matching.isEmpty { Text("No models match").foregroundStyle(.secondary) }
            } footer: {
                if let problem { Text(problem).foregroundStyle(.red) }
                else if matching.count > Self.most { Text("\(matching.count - Self.most) more. Search to find them.") }
            }
            // An own server may not say what it has.
            if account.service == .custom || problem != nil {
                SettingsSection { TextField("Name of the model", text: $own).startsLikeText().submitLabel(.done).onSubmit(useOwn); Button("Use this model", action: useOwn).disabled(own.isEmpty) }
            }
        }
        #if os(iOS)
        .textInputAutocapitalization(.never)
        #endif
        .autocorrectionDisabled()
        .task { await load() }
    }

    private func useOwn() {
        let typed = own.trimmingCharacters(in: .whitespacesAndNewlines)
        if !typed.isEmpty { name = typed; dismiss() }
    }

    private func load() async {
        let service = account.service
        if work == .speech, !service.speechModels.isEmpty { found = Self.with(name, service.speechModels.map { OfferedModel(id: $0) }); return }
        if work == .writing { found = ModelCatalog.shared.known(service) }
        isLoading = true
        defer { isLoading = false }
        do {
            if work == .speech { found = try await account.models().map { OfferedModel(id: $0) } }
            else { let new = try await account.writers(); ModelCatalog.shared.remember(new, from: service); found = Self.with(name, new) }
        } catch is CancellationError {} catch { if found.isEmpty { problem = error.localizedDescription; own = name } }
    }

    /// The chosen one is in the list too, even if the provider no longer mentions it.
    static func with(_ name: String, _ list: [OfferedModel]) -> [OfferedModel] { name.isEmpty || list.contains { $0.id == name } ? list : [OfferedModel(id: name)] + list }
}

struct SpeechModelRow: View {
    let model: SpeechModel
    @Environment(SpeechModels.self) private var models
    @Environment(NoteProcessor.self) private var processor
    /// The longer explanation, shown when the row is tapped.
    @State private var isOpen = false

    private var size: String { (Int64(model.megabytes) * 1_000_000).formatted(.byteCount(style: .file).locale(AppLanguage.current.locale)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Button { withAnimation(.move) { isOpen.toggle() } } label: {
                    HStack(spacing: 12) {
                        LogoTile(image: model.logo)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(model.name).font(.headline).foregroundStyle(Color.primary).lineLimit(1).minimumScaleFactor(0.75)
                            Text(verbatim: "\(model.short) · \(size)").font(.footnote).foregroundStyle(Color.secondary).lineLimit(1).minimumScaleFactor(0.75)
                        }
                        .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain).accessibilityHint("Shows more about this model")
                control
            }
            if isOpen { Text(model.detail).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private var control: some View {
        switch models.states[model] ?? .absent {
        case .absent:
            Button {
                #if os(iOS)
                models.setPaused(false) // Whoever starts another one wants it to load.
                #endif
                models.download(model)
            } label: { symbol("arrow.down").foregroundStyle(.tint).background(Color.primary.opacity(0.07), in: .circle) }.accessibilityLabel("Download \(model.name)")
        case .downloading(let part):
            HStack(spacing: 10) {
                stop
                #if os(iOS)
                Button { models.setPaused(!models.isPaused) } label: { ring(part) { Image(systemName: models.isPaused ? "play.fill" : "pause.fill").font(.caption) } }
                    .accessibilityLabel(models.isPaused ? tr("Resume") : tr("Pause")).accessibilityValue(part.formatted(.percent.precision(.fractionLength(0))))
                #else
                ring(part) { Text(part, format: .percent.precision(.fractionLength(0))).font(.system(size: 9)).monospacedDigit() }
                #endif
            }
        case .preparing: HStack(spacing: 10) { stop; ProgressView().controlSize(.small).frame(width: 36, height: 36).accessibilityLabel("Preparing") }
        case .ready:
            Menu {
                if SpeechModel.transcription.contains(model), models.usable != model { Button("Use this model", systemImage: "checkmark") { models.chosen = model } }
                Button("Remove", systemImage: "trash", role: .destructive) { models.remove(model) }.disabled(processor.isWorking)
            } label: {
                let isInUse = models.usable == model || !SpeechModel.transcription.contains(model)
                symbol(isInUse ? "checkmark" : "ellipsis").foregroundStyle(isInUse ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary)).background(isInUse ? Color.green.opacity(0.16) : Color.primary.opacity(0.07), in: .circle)
            }
            .menuIndicator(.hidden).fixedSize().accessibilityLabel("Options").accessibilityValue(models.usable == model ? tr("In use") : "")
        }
    }

    private func symbol(_ name: String) -> some View { Image(systemName: name).font(.subheadline.weight(.bold)).frame(width: 36, height: 36).contentShape(.circle) }
    private var stop: some View { Button { models.cancel(model) } label: { Image(systemName: "xmark").font(.footnote.weight(.semibold)).foregroundStyle(.secondary).frame(width: 30, height: 36).contentShape(.rect) }.accessibilityLabel("Cancel") }

    /// Fills up as the model arrives.
    private func ring(_ part: Double, @ViewBuilder _ inside: () -> some View) -> some View {
        inside().foregroundStyle(.tint).frame(width: 36, height: 36)
            .background { ZStack { Circle().stroke(Color.primary.opacity(0.12), lineWidth: 3); Circle().trim(from: 0, to: part).stroke(.tint, style: StrokeStyle(lineWidth: 3, lineCap: .round)).rotationEffect(.degrees(-90)) }.padding(1.5) }
            .animation(.steady, value: part).contentShape(.circle)
    }
}
