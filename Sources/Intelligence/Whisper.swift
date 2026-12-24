import FluidAudio
import Foundation
import WhisperKit

struct ModelFile: Codable, Hashable {
    let url: URL
    /// Inside the app's folder, because the folder itself moves with every update of the app.
    let path: String
    let size: Int64
    var place: URL { AppFolder.url.appending(path: path) }
    var isHere: Bool { Self.size(of: place) == size }
    static func size(of url: URL) -> Int64? { (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int64 }
}

/// OpenAI's Whisper, for everything beyond the European languages. WhisperKit runs it on the Neural Engine.
struct Whisper: Sendable {
    let model: SpeechModel
    /// The folder of this size at Argmax, who converted it.
    private let size: String
    /// The original model, for the list of its words.
    private let original: (name: String, version: String)
    private static let converted = (name: "argmaxinc/whisperkit-coreml", version: "0f63a7800b00dd0226abd051b906c246e1907482")

    init?(_ model: SpeechModel) {
        let large = (name: "openai/whisper-large-v3", version: "06f233fe06e710322aca913c1bc4249a0d71fce1")
        switch model {
        case .whisper: size = "openai_whisper-large-v3-v20240930_626MB"; original = large
        case .whisperLarge: size = "openai_whisper-large-v3_947MB"; original = large
        case .whisperSmall: size = "openai_whisper-small_216MB"; original = ("openai/whisper-small", "973afd24965f72e36ca33b3055d56a652f456b4d")
        default: return nil
        }
        self.model = model
    }

    // MARK: Files

    /// Everything the model needs, always in the same version.
    func files() async throws -> [ModelFile] {
        struct Entry: Decodable { let type: String, path: String, size: Int64? }
        func list(_ source: (name: String, version: String), _ folder: String) async throws -> [Entry] {
            let (data, answer) = try await URLSession.shared.data(from: try ModelRegistry.apiModels(source.name, "tree/\(source.version)\(folder)"))
            guard (answer as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            return try JSONDecoder().decode([Entry].self, from: data).filter { $0.type == "file" && !$0.path.split(separator: "/").contains("..") }
        }
        func file(_ entry: Entry, _ source: (name: String, version: String), _ inside: String) throws -> ModelFile {
            ModelFile(url: try ModelRegistry.resolveModel(source.name, entry.path, revision: source.version), path: "SpeechModels/\(model.rawValue)/model/\(inside)", size: entry.size ?? 0)
        }
        let parts = try await list(Self.converted, "/\(size)?recursive=true").filter { $0.path.hasPrefix(size + "/") }
        let words = try await list(original, "").filter { ["tokenizer.json", "tokenizer_config.json"].contains($0.path) }
        guard parts.count > 5, words.count == 2 else { throw URLError(.cannotParseResponse) }
        return try parts.map { try file($0, Self.converted, String($0.path.dropFirst(size.count + 1))) } + words.map { try file($0, original, $0.path) }
    }

    /// Loads what isn't here yet. On the iPhone, iOS has usually done that already.
    func download(report: @escaping @Sendable (Double) -> Void) async throws {
        let files = try await files(), total = Double(files.reduce(0) { $0 + $1.size })
        var done = Double(files.filter(\.isHere).reduce(0) { $0 + $1.size })
        for file in files where !file.isHere {
            try Task.checkCancellation()
            let before = done
            let (made, answer) = try await URLSession.shared.download(from: file.url, delegate: Watcher { report((before + $0 * Double(file.size)) / total) })
            guard (answer as? HTTPURLResponse)?.statusCode == 200, ModelFile.size(of: made) == file.size else { throw URLError(.badServerResponse) }
            try FileManager.default.createDirectory(at: file.place.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? FileManager.default.removeItem(at: file.place)
            try FileManager.default.moveItem(at: made, to: file.place)
            done += Double(file.size)
            report(done / total)
        }
    }

    private final class Watcher: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        private let report: @Sendable (Double) -> Void
        private var watch: NSKeyValueObservation?
        init(_ report: @escaping @Sendable (Double) -> Void) { self.report = report }
        func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) { watch = task.progress.observe(\.fractionCompleted) { [report] progress, _ in report(progress.fractionCompleted) } }
    }

    // MARK: Work

    /// `isFirst`: iOS translates the model for this device, which takes a while. Part after part, to need less memory.
    func load(isFirst: Bool = false) async throws -> WhisperKit {
        // iOS allows no graphics work in the background, so everything keeps to the Neural Engine.
        try await WhisperKit(WhisperKitConfig(modelFolder: model.folder.appending(path: "model").path, tokenizerFolder: model.folder.appending(path: "model"),
                                              computeOptions: ModelComputeOptions(audioEncoderCompute: .cpuAndNeuralEngine, textDecoderCompute: .cpuAndNeuralEngine),
                                              verbose: false, prewarm: isFirst, load: !isFirst, download: false))
    }

    static func listen(_ url: URL, with whisper: WhisperKit, _ spoken: [String], report: @escaping @Sendable (Double) -> Void) async throws -> [Transcript.Word] {
        let known = spoken.map(SpokenLanguages.whisper), isFixed = known.count == 1
        // Without one fixed language, the parts are short, because each is written in the language it begins with.
        var source = try AudioParts(url), words: [Transcript.Word] = [], last: String?
        while let (start, sound) = try source.next(shortest: isFixed ? 90 : 40, longest: isFixed ? 120 : 58) {
            try Task.checkCancellation()
            // Whisper makes up words where nobody speaks.
            if let loudest = loudest(sound) {
                var language = known.first
                if !isFixed {
                    let heard = try await whisper.detectLangauge(audioArray: Array(sound[loudest...])).language
                    language = known.isEmpty || known.contains(heard) ? heard : last ?? known.first
                    last = language
                }
                let made = try await whisper.transcribe(audioArray: sound, decodeOptions: DecodingOptions(language: language, detectLanguage: false, skipSpecialTokens: true, wordTimestamps: true))
                for segment in made.flatMap(\.segments) {
                    if let timed = segment.words, !timed.isEmpty { words += timed.map { Transcript.Word(text: $0.word, start: start + Double($0.start), end: start + Double($0.end)) } }
                    else { words.append(Transcript.Word(text: segment.text, start: start + Double(segment.start), end: start + Double(segment.end))) }
                }
            }
            if start > 0 || source.done < 1 { report(source.done) }
        }
        return words
    }

    /// Where the loudest half minute begins. Nil when there is only silence.
    static func loudest(_ sound: [Float]) -> Int? {
        let second = AudioParts.rate, window = 30 * second
        var best = 0, most: Float = 0, peak: Float = 0
        for start in stride(from: 0, to: max(1, sound.count - window / 3), by: window / 2) {
            var energy: Float = 0
            for index in stride(from: start, to: min(start + window, sound.count), by: 4) { energy += sound[index] * sound[index]; peak = max(peak, abs(sound[index])) }
            if energy > most { most = energy; best = start }
        }
        return peak > 0.003 ? best : nil
    }
}
