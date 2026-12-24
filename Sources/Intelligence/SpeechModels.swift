import CoreML
import FluidAudio
import Foundation
import Observation
import SwiftData

/// A model that can be downloaded to this iPhone.
enum SpeechModel: String, CaseIterable, Identifiable {
    case ultra, whisper, whisperLarge, whisperSmall, cohere, redux, separation, speakers
    var id: String { rawValue }

    static let transcription: [SpeechModel] = [.ultra, .whisper, .whisperLarge, .whisperSmall, .cohere, .redux]
    /// The ones that run on this device. The large Whisper models need an iPhone 13 or later, an iPhone 12 gets the small one.
    static let offered: [SpeechModel] = {
        let phone = ThisDevice.generation
        return transcription.filter { model in
            switch model { case .whisper, .whisperLarge: phone.map { $0 >= 14 } ?? true; case .whisperSmall: phone == 13; default: true }
        }
    }()

    var name: String {
        switch self { case .ultra: "Parakeet Ultra"; case .cohere: "Cohere Transcribe Nano"; case .redux: "Parakeet Redux"; case .whisper: "Whisper Turbo"; case .whisperLarge: "Whisper Large"; case .whisperSmall: "Whisper Small"; case .separation: tr("Speaker separation"); case .speakers: tr("Voice recognition") }
    }
    var detail: String {
        switch self {
        case .ultra: tr("Fast and accurate. Hears 25 European languages by itself, also when they change. It can't be held to one language.")
        case .cohere: tr("Keeps to the language you choose under Spoken languages, so foreign words don't switch it. 14 languages.")
        case .redux: tr("Like Ultra, but a smaller download and a little less accurate.")
        case .whisper: tr("Knows 100 languages, such as Hindi, Turkish, Thai or Hebrew, and can be held to the one you choose under Spoken languages. Slower than Ultra.")
        case .whisperLarge: tr("Like Whisper Turbo, but more accurate in less common languages. Larger and slower.")
        case .whisperSmall: tr("Whisper for this iPhone. Less accurate than the larger ones, which need an iPhone 13 or later.")
        case .separation: tr("Finds out who is speaking when. Tells up to eight people apart.")
        case .speakers: tr("Recognizes the voices you have named.")
        }
    }
    /// The one line that tells them apart.
    var short: String {
        switch self {
        case .ultra: tr("25 European languages")
        case .cohere: tr("14 languages")
        case .redux: tr("Smaller, less accurate")
        case .whisper, .whisperSmall: tr("100 languages")
        case .whisperLarge: tr("100 languages, more accurate")
        case .separation: tr("Who speaks when")
        case .speakers: tr("Recognizes named voices")
        }
    }
    /// The logo of who made it.
    var logo: String { switch self { case .ultra, .redux: "logo-moondream"; case .cohere: "logo-cohere"; case .whisper, .whisperLarge, .whisperSmall: "logo-openai"; case .separation: "logo-nvidia"; case .speakers: "logo-pyannote" } }
    /// Megabytes to download, rounded.
    var megabytes: Int { switch self { case .ultra: 630; case .cohere: 510; case .redux: 220; case .whisper: 630; case .whisperLarge: 951; case .whisperSmall: 220; case .separation: 102; case .speakers: 22 } }
    /// The languages it can write.
    var languages: Set<String> {
        switch self {
        case .ultra, .redux: ["bg", "hr", "cs", "da", "nl", "en", "et", "fi", "fr", "de", "el", "hu", "it", "lv", "lt", "mt", "pl", "pt", "ro", "sk", "sl", "es", "sv", "ru", "uk"]
        case .cohere: ["en", "fr", "de", "es", "it", "pt", "nl", "pl", "el", "ar", "ja", "zh", "ko", "vi"]
        case .whisper, .whisperLarge, .whisperSmall: Set(SpokenLanguages.all)
        case .separation, .speakers: []
        }
    }
    /// The size of a part of it, in words.
    func size(_ part: Double) -> String { Int64((Double(megabytes) * part).rounded() * 1_000_000).formatted(.byteCount(style: .file, spellsOutZero: false).locale(AppLanguage.current.locale)) }
    var folder: URL { AppFolder.url.appending(path: "SpeechModels/\(rawValue)", directoryHint: .isDirectory) }
    /// Written after everything has arrived, so a broken download never counts as ready.
    var marker: URL { folder.appending(path: "ready") }
    static let cohereFiles = Repo.cohereTranscribe2NanoCoreml
    var version: AsrModelVersion { self == .redux ? .redux : .ultra }
}

/// The speech models on this iPhone: which are here, downloading and deleting them.
@MainActor @Observable
final class SpeechModels {
    enum ModelState: Equatable { case absent, downloading(Double), preparing, ready }

    private(set) var states: [SpeechModel: ModelState] = [:]
    private(set) var error: String?
    var chosen: SpeechModel { didSet { UserDefaults.standard.set(chosen.rawValue, forKey: "speechModel") } }
    /// Called when a model becomes ready, so waiting notes can start.
    @ObservationIgnored var becameReady: () -> Void = {}

    /// The model that will be used: the chosen one, or the other if only that one is on the iPhone.
    var usable: SpeechModel? { states[chosen] == .ready ? chosen : SpeechModel.transcription.first { states[$0] == .ready } }
    /// The same, unless it doesn't know a language the user has chosen and another one on this device does.
    func usable(for spoken: [String]) -> SpeechModel? {
        guard let usable, !usable.languages.isSuperset(of: spoken) else { return usable }
        return SpeechModel.transcription.first { states[$0] == .ready && $0.languages.isSuperset(of: spoken) } ?? usable
    }
    /// Says which of the chosen languages the model in use can't write, and which one can.
    var gap: String? {
        let spoken = SpokenLanguages.chosen
        guard Place.speech == .device, let model = usable(for: spoken), let better = SpeechModel.offered.first(where: { $0.languages.isSuperset(of: spoken) }) else { return nil }
        let missing = spoken.filter { !model.languages.contains($0) }
        return missing.isEmpty ? nil : tr("\(model.name) doesn't know \(missing.map(SpokenLanguages.name).listed). \(better.name) does.")
    }

    /// The user has paused the downloads. They stay paused when the app is opened again.
    private(set) var isPaused = UserDefaults.standard.bool(forKey: "pausedModels") { didSet { UserDefaults.standard.set(isPaused, forKey: "pausedModels") } }
    private var isLoading: Bool { states.values.contains { if case .downloading = $0 { true } else { false } } }

    /// What has become ready since the last display on the Lock Screen went away.
    @ObservationIgnored private var arrived: SpeechModel?
    /// Something is really being loaded: the user asked for it just now, or bytes have come in. Only then a display may appear.
    @ObservationIgnored private var isMoving = false
    @ObservationIgnored private var downloads: [SpeechModel: Task<Void, Never>] = [:]

    init() {
        chosen = SpeechModel(rawValue: UserDefaults.standard.string(forKey: "speechModel") ?? "") ?? .ultra
        for model in SpeechModel.allCases { states[model] = FileManager.default.fileExists(atPath: model.marker.path) ? .ready : .absent }
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        #if os(iOS)
        ModelDownloads.shared.isPreparing = { [weak self] in self?.states.values.contains(.preparing) == true }
        ModelDownloads.shared.hold(isPaused)
        // iOS may have closed the app in the middle of a download, which it finished by itself.
        let wanted = SpeechModel.allCases.filter { wanted.contains($0.rawValue) && states[$0] == .absent }
        if wanted.isEmpty { isPaused = false; ModelDownloads.shared.hold(false); ProgressActivity.downloads.end(nil) } else { for model in wanted { download(model, isResumed: true) } }
        #endif
    }

    /// Downloads the user asked for that aren't finished yet.
    @ObservationIgnored private var wanted: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: "wantedModels") ?? []) }
        set { UserDefaults.standard.set(Array(newValue), forKey: "wantedModels") }
    }

    /// `isResumed`: the app goes on with this by itself after a start. Often everything has arrived already and only has to be made ready.
    func download(_ model: SpeechModel, isResumed: Bool = false) {
        guard states[model] == .absent else { return }
        error = nil
        guard DiskSpace.has(Int64(model.megabytes) * 1_000_000 + 200_000_000) else {
            error = tr("\(model.name) needs about \(model.megabytes) MB, and there isn't enough free storage on this \(ThisDevice.name).")
            wanted.remove(model.rawValue)
            return
        }
        #if os(iOS)
        states[model] = ModelDownloads.isComplete(model) ? .preparing : .downloading(0)
        #else
        states[model] = .downloading(0)
        #endif
        wanted.insert(model.rawValue)
        if !isResumed { isMoving = true }
        // Without these everybody in a recording would count as one speaker.
        if SpeechModel.transcription.contains(model) { download(.separation, isResumed: isResumed); download(.speakers, isResumed: isResumed) }
        showProgress()
        let report: ProgressHandler = { progress in
            Task { @MainActor [weak self] in
                guard let self, let state = self.states[model], state != .ready, state != .absent else { return }
                if case .compiling = progress.phase { self.states[model] = .preparing; return }
                let part = (progress.fractionCompleted * 100).rounded() / 100
                if state != .downloading(part), state != .preparing { self.states[model] = .downloading(part) }
            }
        }
        downloads[model] = Task {
            do {
                var folder = model.folder
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                try folder.setResourceValues(values)
                #if os(iOS)
                do {
                    try await ModelDownloads.shared.fetch(model) { part in
                        let part = (part * 100).rounded(.down) / 100
                        if self.states[model] != .downloading(part) { self.isMoving = true; self.states[model] = .downloading(part); self.showProgress() }
                    }
                    states[model] = .preparing
                    showProgress()
                } catch {
                    try Task.checkCancellation()
                    PlaudLog.write("\(model.rawValue): iOS didn't download it, trying directly: \(error)")
                }
                let time = BackgroundTime()
                defer { time.end() }
                #endif
                if model == .separation { _ = try await SpeakerTrack.load(from: folder, units: SpeechModel.speakerConfiguration.computeUnits, progress: report) }
                else if model == .speakers { _ = try await OfflineDiarizerModels.load(from: folder, configuration: SpeechModel.speakerConfiguration, progressHandler: report) }
                else if let whisper = Whisper(model) {
                    try await whisper.download { part in
                        let part = (part * 100).rounded(.down) / 100
                        Task { @MainActor in if case .downloading = self.states[model], self.states[model] != .downloading(part) { self.states[model] = .downloading(part) } }
                    }
                    states[model] = .preparing
                    _ = try await whisper.load(isFirst: true)
                }
                else if model == .cohere { try await ModelHub.download(SpeechModel.cohereFiles, to: folder.appending(path: "model"), progressHandler: report) }
                else { _ = try await AsrModels.download(to: folder.appending(path: "model"), version: model.version, encoderComputeUnits: SpeechModel.units, progressHandler: report) }
                try Task.checkCancellation()
                try Data().write(to: model.marker)
                states[model] = .ready
                wanted.remove(model.rawValue)
                if arrived == nil || SpeechModel.transcription.contains(model) { arrived = model }
                if SpeechModel.transcription.contains(model), usable == model { chosen = model }
                becameReady()
            } catch {
                if !Task.isCancelled { self.error = tr("\(model.name) couldn't be downloaded. \(error.localizedDescription)") }
                states[model] = .absent
                wanted.remove(model.rawValue)
            }
            downloads[model] = nil
            showProgress()
        }
    }

    /// On the Lock Screen and in the Dynamic Island. Everything that is being downloaded counts as one.
    private func showProgress() {
        #if os(iOS)
        var done = 0.0, all = 0.0, isLoading = false
        let busy = SpeechModel.allCases.filter { states[$0] != .ready && states[$0] != .absent }
        guard let main = busy.first else {
            // Stopping a download isn't finishing one, so without anything new the display just goes away.
            let new = arrived, wasMoving = isMoving
            arrived = nil; isMoving = false
            if isPaused { setPaused(false) }
            guard wasMoving else { return ProgressActivity.downloads.end(nil) }
            if error != nil { return ProgressActivity.downloads.end(.init(title: tr("Speech models"), detail: tr("The download stopped. Open the app to try again."), part: 0, phase: .failed)) }
            return ProgressActivity.downloads.end(usable == nil ? nil : new.map { .init(title: $0.name, detail: tr("Ready to use"), part: 1, phase: .done) })
        }
        for model in busy {
            all += Double(model.megabytes)
            if case .downloading(let part) = states[model] { done += part * Double(model.megabytes); isLoading = true } else { done += Double(model.megabytes) }
        }
        func size(_ megabytes: Double) -> String { Int64(megabytes * 1_000_000).formatted(.byteCount(style: .file).locale(AppLanguage.current.locale)) }
        ProgressActivity.downloads.show(main.name, !isLoading ? tr("Preparing") : isPaused ? tr("Paused") : tr("Downloading"), part: done / all,
                                        amount: isLoading ? tr("\(size(done)) of \(size(all))") : nil, phase: !isLoading ? .preparing : isPaused ? .paused : .running, mayAppear: isMoving)
        #endif
    }

    #if os(iOS)
    func setPaused(_ on: Bool) {
        guard isPaused != on, !on || isLoading else { return }
        isPaused = on
        if !on { isMoving = true }
        ModelDownloads.shared.hold(on)
        if isLoading { showProgress() }
    }
    #endif

    func cancelAll() { for model in downloads.keys { cancel(model) } }

    /// Stops a download. What has arrived stays, so the next try continues from there.
    func cancel(_ model: SpeechModel) { downloads[model]?.cancel() }

    func remove(_ model: SpeechModel) {
        guard states[model] == .ready else { return }
        try? FileManager.default.removeItem(at: model.folder)
        states[model] = .absent
    }
}

extension SpeechModel {
    // The simulator has no Neural Engine.
    #if targetEnvironment(simulator)
    static let units: MLComputeUnits? = .cpuOnly
    #else
    static let units: MLComputeUnits? = nil
    #endif
    /// iOS allows no graphics work in the background, where recordings are often finished, so this keeps to the Neural Engine.
    static var speakerConfiguration: MLModelConfiguration {
        let made = MLModelConfiguration()
        #if os(iOS)
        made.computeUnits = units ?? .cpuAndNeuralEngine
        #else
        made.computeUnits = .all
        #endif
        return made
    }
    static var configuration: MLModelConfiguration? {
        guard let units else { return nil }
        let made = MLModelConfiguration()
        made.computeUnits = units
        return made
    }
}
