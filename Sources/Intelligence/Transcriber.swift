import CoreML
import FluidAudio
import Foundation
import WhisperKit

struct AppError: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

/// Turns one audio file into text: on this device, on the user's Mac, or through one of their providers.
@MainActor
final class Transcriber {
    typealias Progress = @MainActor (TranscribingStage) -> Void

    let models: SpeechModels
    private enum Engine { case parakeet(AsrManager), cohere(CoherePipeline, CoherePipeline.LoadedModels), whisper(WhisperKit) }
    private var engine: (model: SpeechModel, engine: Engine)?

    init(models: SpeechModels) { self.models = models }

    /// The end of the queue, because the model can only do one file at a time.
    private var last: Task<Void, Never>?

    var isReady: Bool {
        switch Place.speech {
        case .api: return Account.active(.speech)?.isUsable == true
        case .mac:
            #if os(iOS)
            return MacLink.shared.paired != nil || models.usable != nil
            #else
            return models.usable != nil
            #endif
        case .device: return models.usable != nil
        }
    }

    /// What is missing when it isn't ready.
    var help: String {
        switch Place.speech { case .api: tr("Add your key for the provider in Settings first."); case .mac: tr("Connect your Mac in Settings first."); case .device: tr("Download a speech model first.") }
    }

    /// The number of speakers is found out unless it is given.
    func transcribe(_ url: URL, languages: [String] = SpokenLanguages.chosen, speakers: Int? = nil, progress: @escaping Progress = { _ in }) async throws -> [Segment] {
        try AudioFiles.check(url)
        #if os(iOS)
        if Place.speech == .mac {
            do { return try await MacLink.shared.transcribe(url, speakers: speakers, progress: progress) }
            catch let error as MacUnreachable { if models.usable == nil { throw error } } // The iPhone does it instead.
        }
        #endif
        var words = try await words(in: url, languages, progress: progress)
        guard !words.isEmpty else { return [] }
        var turns: [Transcript.Turn] = []
        // A transcript without speakers is better than none. Many providers have named them already.
        if speakers == 1 { for index in words.indices { words[index].speaker = nil } }
        else if canSeparate, speakers != nil || words.allSatisfy({ $0.speaker == nil }) {
            progress(.speakers(0))
            let report: @Sendable (Double) -> Void = { part in Task { @MainActor in progress(.speakers(part)) } }
            if models.states[.separation] == .ready, let named = try await track(url, words, speakers, report) { return Transcript.paragraphs(named, turns: []) }
            guard models.states[.speakers] == .ready else { return Transcript.paragraphs(words, turns: []) }
            do { turns = try await Self.speakers(in: url, count: speakers, report: report) } catch {
                PlaudLog.write("speakers failed, trying without the Neural Engine: \(error)")
                try Task.checkCancellation()
                let simple = SpeechModel.speakerConfiguration
                simple.computeUnits = .cpuOnly
                do { turns = try await Self.speakers(in: url, count: speakers, with: simple, report: report) } catch { PlaudLog.write("speakers failed: \(error)") }
            }
            PlaudLog.write("speakers: \(Set(turns.map(\.speaker)).count) found in \(turns.count) turns")
            if !turns.isEmpty { for index in words.indices { words[index].speaker = nil } }
        } else if !canSeparate { PlaudLog.write("speakers: the model isn't here") }
        return Transcript.paragraphs(words, turns: turns)
    }

    private var canSeparate: Bool { models.states[.separation] == .ready || models.states[.speakers] == .ready }

    /// Nil when it didn't work or heard too few people. The older model tries then.
    private func track(_ url: URL, _ words: [Transcript.Word], _ count: Int?, _ report: @escaping @Sendable (Double) -> Void) async throws -> [Transcript.Word]? {
        for units in [SpeechModel.speakerConfiguration.computeUnits, .cpuOnly] {
            do {
                let named = try await SpeakerTrack.make(from: url, units: units, report: report).assign(words, count: count)
                PlaudLog.write("speakers: \(named.map { "\(Set($0.compactMap(\.speaker)).count) found" } ?? "too few found") with the large model")
                return named
            } catch {
                try Task.checkCancellation()
                PlaudLog.write("speakers: the large model failed: \(error)")
            }
        }
        return nil
    }

    /// Only the words, for dictation.
    func dictate(_ url: URL) async throws -> String {
        guard AudioFiles.isThere(url) else { return "" }
        #if os(iOS)
        // For a few words the iPhone's own model is faster than sending them.
        if Place.speech == .mac, models.usable == nil { return try await Transcript.joined(MacLink.shared.transcribe(url) { _ in }.map(\.text)) }
        #endif
        return try await Transcript.joined(words(in: url, SpokenLanguages.chosen) { _ in }.map(\.text))
    }

    private func words(in url: URL, _ languages: [String], progress: @escaping Progress) async throws -> [Transcript.Word] {
        guard Place.speech == .api else { return try await onDevice(url, languages, progress: progress) }
        guard let account = Account.active(.speech), account.isUsable else { throw AppError(help) }
        return try await account.ready(for: .speech).transcribe(url, languages: languages) { stage in Task { @MainActor in progress(stage) } }
    }

    /// Frees the memory the model needs.
    func unload() { engine = nil }

    private func onDevice(_ url: URL, _ languages: [String], progress: @escaping Progress) async throws -> [Transcript.Word] {
        let before = last
        let turn = Task { await before?.value; return try await self.run(url, languages, progress: progress) }
        last = Task { _ = await turn.result }
        return try await turn.value
    }

    private func run(_ url: URL, _ languages: [String], progress: @escaping Progress) async throws -> [Transcript.Word] {
        guard let model = models.usable(for: languages) else { throw AppError(tr("Download a speech model first.")) }
        let current: Engine
        if let engine, engine.model == model { current = engine.engine } else {
            engine = nil
            progress(.preparing)
            current = try await Self.load(model)
            engine = (model, current)
        }
        progress(.listening(nil))
        let report: @Sendable (Double) -> Void = { part in Task { @MainActor in progress(.listening(part)) } }
        switch current {
        case .parakeet(let manager):
            do { return try await Self.listen(url, with: manager, version: model.version, languages, report: report) }
            catch ASRError.invalidAudioData { return [] } // Too short to hold a word.
        case .cohere(let pipeline, let loaded): return try await Self.listen(url, with: pipeline, loaded, languages, report: report)
        case .whisper(let whisper): return try await Whisper.listen(url, with: whisper, languages, report: report)
        }
    }

    nonisolated private static func load(_ model: SpeechModel) async throws -> Engine {
        if let whisper = Whisper(model) { return .whisper(try await whisper.load()) }
        let folder = model.folder.appending(path: "model")
        if model == .cohere {
            let place = folder.appending(path: SpeechModel.cohereFiles.folderName)
            return .cohere(CoherePipeline(), try await CoherePipeline.loadModels(encoderDir: place, decoderDir: place, vocabDir: place, model: .transcribe2Nano,
                                                                                computeUnits: SpeechModel.units, alignmentComputeUnits: .cpuOnly)) // iOS allows no graphics work in the background.
        }
        let loaded = try await AsrModels.load(from: folder, configuration: SpeechModel.configuration, version: model.version, encoderComputeUnits: SpeechModel.units)
        let manager = AsrManager()
        try await manager.loadModels(loaded)
        return .parakeet(manager)
    }

    /// Counts finished windows, which can end out of order.
    private final class Counter: @unchecked Sendable { var done = 0 }

    nonisolated private static func listen(_ url: URL, with manager: AsrManager, version: AsrModelVersion, _ spoken: [String], report: @escaping @Sendable (Double) -> Void) async throws -> [Transcript.Word] {
        let counter = Counter()
        await manager.setWindowHandler { window in
            counter.done += 1
            report(min(1, Double(counter.done) / Double(max(1, window.windowCount))))
        }
        // This model hears the language by itself. Naming one only keeps it to that alphabet.
        var state = try TdtDecoderState(decoderLayers: version.decoderLayers)
        let result = try await manager.transcribeDiskBacked(url, decoderState: &state, language: spoken.count == 1 ? Language(rawValue: spoken[0]) : nil)
        await manager.setWindowHandler(nil)
        return buildWordTimings(from: result.tokenTimings ?? []).map { Transcript.Word(text: $0.word, start: $0.startTime, end: $0.endTime) }
    }

    nonisolated private static func listen(_ url: URL, with pipeline: CoherePipeline, _ models: CoherePipeline.LoadedModels, _ spoken: [String], report: @escaping @Sendable (Double) -> Void) async throws -> [Transcript.Word] {
        // One chosen language is kept to. Otherwise the model works out the language anew every half minute.
        let language = spoken.count == 1 ? CohereAsrConfig.Language(rawValue: spoken[0]) : nil
        var source = try AudioParts(url), words: [Transcript.Word] = []
        while let (start, sound) = try source.next(shortest: 90, longest: 120) {
            try Task.checkCancellation()
            let made = try await pipeline.transcribeLong(audio: sound, models: models, language: language, skipSilentWindows: true)
            if let timed = made.wordTimings, !timed.isEmpty { words += timed.map { Transcript.Word(text: $0.word, start: start + $0.startTime, end: start + $0.endTime) } }
            else if !made.text.isEmpty { words.append(Transcript.Word(text: made.text, start: start, end: start + Double(sound.count) / Double(AudioParts.rate))) }
            if start > 0 || source.done < 1 { report(source.done) }
        }
        return words
    }

    nonisolated private static func speakers(in url: URL, count: Int?, with setup: MLModelConfiguration = SpeechModel.speakerConfiguration, report: @escaping @Sendable (Double) -> Void) async throws -> [Transcript.Turn] {
        var config = OfflineDiarizerConfig()
        config.clustering.numSpeakers = count
        // Slower than the library's usual settings, but it misses fewer short turns.
        config.segmentation.stepRatio = 0.1
        config.segmentation.batchSize = 8
        config.embedding.minSegmentDurationSeconds = 0
        config.postProcessing.exclusiveSegments = true
        let manager = OfflineDiarizerManager(config: config)
        manager.initialize(models: try await OfflineDiarizerModels.load(from: SpeechModel.speakers.folder, configuration: setup))
        return try await manager.process(url) { done, all in report(Double(done) / Double(max(1, all))) }.segments
            .map { Transcript.Turn(speaker: $0.speakerId, start: Double($0.startTimeSeconds), end: Double($0.endTimeSeconds)) }
    }
}
