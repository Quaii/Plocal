import AVFoundation
import CoreML
import FluidAudio
import Foundation
import Observation

/// A person whose voice the app knows.
struct Voice: Codable, Identifiable, Equatable {
    /// How a voice sounded in one place, as numbers. Speech can't be made from it.
    struct Print: Codable, Equatable { let source: String, values: [Float] }

    var id = UUID()
    var name = ""
    /// The user. The name then comes from the profile.
    var isMe = false
    var prints: [Print] = []

    @MainActor var shownName: String { isMe ? Voices.myName : name }
}

/// The voices the app knows. They stay on this device, and transcripts get their names from them, whatever made the transcript.
@MainActor @Observable
final class Voices {
    static let shared = Voices(file: AppFolder.url.appending(path: "Voices.json"))
    static let onKey = "recognisesVoices"
    static let microphone = "microphone"
    static var isOn: Bool { UserDefaults.standard.object(forKey: onKey) as? Bool ?? true }
    static var myName: String {
        let name = (UserDefaults.standard.string(forKey: "name") ?? "").trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? tr("Me") : name
    }

    private(set) var all: [Voice]
    @ObservationIgnored private let file: URL

    var me: Voice? { all.first(where: \.isMe) }
    var others: [Voice] { all.filter { !$0.isMe }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending } }

    init(file: URL) {
        self.file = file
        all = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([Voice].self, from: $0) } ?? []
    }

    private func save() {
        do { try JSONEncoder().encode(all).write(to: file, options: .atomic) } catch { PlaudLog.write("voices not saved: \(error)") }
    }

    // MARK: Changing

    enum Person: Hashable { case me, known(UUID), new(String) }

    func name(of person: Person) -> String {
        switch person { case .me: Self.myName; case .known(let id): all.first { $0.id == id }?.shownName ?? ""; case .new(let name): name }
    }

    /// Adds how a person sounds. A few places are kept, because a voice sounds different in each.
    func learn(_ values: [Float], of person: Person, from source: String) {
        // The user may have picked the wrong person for this voice before.
        for index in all.indices { all[index].prints.removeAll { $0.source == source && (source == Self.microphone || Self.likeness($0.values, values) > 0.95) } }
        let index: Int
        switch person {
        case .me: index = all.firstIndex(where: \.isMe) ?? add(Voice(isMe: true))
        case .known(let id): guard let found = all.firstIndex(where: { $0.id == id }) else { return }; index = found
        case .new(let name): index = all.firstIndex { !$0.isMe && $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame } ?? add(Voice(name: name))
        }
        all[index].prints = Array((all[index].prints + [.init(source: source, values: values)]).suffix(6))
        all.removeAll(where: \.prints.isEmpty)
        save()
    }

    private func add(_ voice: Voice) -> Int { all.append(voice); return all.count - 1 }
    func rename(_ id: UUID, to name: String) { if let index = all.firstIndex(where: { $0.id == id }) { all[index].name = name; save() } }
    func remove(_ id: UUID) { all.removeAll { $0.id == id }; save() }

    // MARK: Recognising

    /// How alike two voices are. The same person is usually above 0.6, different people are below 0.4.
    nonisolated static func likeness(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count, !a.isEmpty else { return -1 }
        var product: Float = 0, first: Float = 0, second: Float = 0
        for index in a.indices { product += a[index] * b[index]; first += a[index] * a[index]; second += b[index] * b[index] }
        return first > 0 && second > 0 ? product / (first * second).squareRoot() : -1
    }

    /// Which known person each speaker is. Unclear cases are left out, because a wrong name is worse than none.
    nonisolated static func match(_ speakers: [String: [Float]], with voices: [Voice]) -> [String: UUID] {
        var pairs: [(speaker: String, voice: UUID, likeness: Float)] = []
        for (speaker, values) in speakers {
            let all = voices.map { voice in (voice.id, voice.prints.map { likeness($0.values, values) }.max() ?? -1) }.sorted { $0.1 > $1.1 }
            guard let best = all.first, best.1 >= 0.42, all.count < 2 || best.1 - all[1].1 >= 0.08 else { continue }
            pairs.append((speaker, best.0, best.1))
        }
        var found: [String: UUID] = [:]
        // One person is normally one speaker. Only when both are very alike was one person taken for two.
        for pair in pairs.sorted(by: { $0.likeness > $1.likeness }) where pair.likeness >= 0.75 || !found.values.contains(pair.voice) { found[pair.speaker] = pair.voice }
        return found
    }

    /// Puts names in place of Speaker 1, Speaker 2 and so on, where the voice is known. Names the user gave stay.
    func named(_ segments: [Segment], in audio: URL, always: Bool = false) async -> [Segment] {
        let known = all, unnamed = Set(segments.map(\.speaker)).filter(Self.isUnnamed)
        guard Self.isOn || always, !known.isEmpty, !unnamed.isEmpty, VoicePrints.isReady else { return segments }
        do {
            var speakers: [String: [Float]] = [:]
            for (speaker, values) in try await VoicePrints.make(from: audio, segments: segments, speakers: unnamed) { speakers[speaker] = values }
            let found = Self.match(speakers, with: known)
            for (speaker, values) in speakers {
                let best = known.map { voice in voice.prints.map { Self.likeness($0.values, values) }.max() ?? -1 }.max() ?? -1
                PlaudLog.write("voices: \(found[speaker] == nil ? "unknown" : "recognised"), likeness \((best * 100).rounded() / 100)")
            }
            return segments.map { segment in
                guard let id = found[segment.speaker], let voice = known.first(where: { $0.id == id }) else { return segment }
                var new = segment
                new.speaker = voice.shownName
                return new
            }
        } catch {
            PlaudLog.write("voices failed: \(error)")
            return segments
        }
    }

    /// Whether this is only a number, such as Speaker 2 in any of the app's languages.
    nonisolated static func isUnnamed(_ speaker: String) -> Bool { speaker.last?.isNumber == true && speaker.split(separator: " ").count <= 2 }
}

/// Measures how people sound, with the same model that tells speakers apart.
enum VoicePrints {
    static var isReady: Bool { FileManager.default.fileExists(atPath: SpeechModel.speakers.marker.path) }

    /// The clearest stretches of a speaker: long ones, without the edges where others may talk. Nil when there is too little.
    static func spans(of speaker: String, in segments: [Segment]) -> [Range<Double>]? {
        var spans: [Range<Double>] = [], total = 0.0
        for segment in segments.filter({ $0.speaker == speaker }).sorted(by: { $0.end - $0.start > $1.end - $1.start }) {
            let start = segment.start + 0.2, end = min(segment.end - 0.2, start + 10)
            guard end - start >= 1.5, spans.count < 6 else { break }
            spans.append(start..<end)
            total += end - start
        }
        return total >= 4 ? spans : nil
    }

    static func make(from audio: URL, segments: [Segment], speakers: Set<String>) async throws -> [String: [Float]] {
        let wanted = speakers.compactMap { speaker in spans(of: speaker, in: segments).map { (speaker, $0) } }
        guard !wanted.isEmpty else { return [:] }
        let made = try await measure(audio, wanted.flatMap(\.1))
        var out: [String: [Float]] = [:], next = 0
        for (speaker, spans) in wanted { out[speaker] = mean(Array(made[next..<(next + spans.count)])); next += spans.count }
        return out
    }

    /// For a recording with one voice only.
    static func make(from audio: URL) async throws -> [Float]? {
        let file = try AVAudioFile(forReading: audio), length = Double(file.length) / file.processingFormat.sampleRate
        let spans = stride(from: 0.3, to: length - 2, by: 8).map { $0..<min($0 + 8, length - 0.2) }
        guard !spans.isEmpty else { return nil }
        return mean(try await measure(audio, spans))
    }

    static func mean(_ prints: [[Float]]) -> [Float] {
        guard let first = prints.first else { return [] }
        var sum = [Float](repeating: 0, count: first.count)
        for print in prints {
            let length = print.reduce(0) { $0 + $1 * $1 }.squareRoot()
            if length > 0, print.count == sum.count { for index in sum.indices { sum[index] += print[index] / length } }
        }
        let length = sum.reduce(0) { $0 + $1 * $1 }.squareRoot()
        return length > 0 ? sum.map { $0 / length } : sum
    }

    private static func measure(_ audio: URL, _ spans: [Range<Double>]) async throws -> [[Float]] {
        do { return try await measure(audio, spans, with: SpeechModel.speakerConfiguration) } catch {
            PlaudLog.write("voices failed, trying without the Neural Engine: \(error)")
            try Task.checkCancellation()
            let simple = SpeechModel.speakerConfiguration
            simple.computeUnits = .cpuOnly
            return try await measure(audio, spans, with: simple)
        }
    }

    /// Reads only the stretches that are needed, so a recording of hours takes no longer than a short one.
    nonisolated private static func measure(_ audio: URL, _ spans: [Range<Double>], with setup: MLModelConfiguration) async throws -> [[Float]] {
        let file = try AVAudioFile(forReading: audio), rate = file.processingFormat.sampleRate, converter = AudioConverter()
        var sound: [Float] = [], places: [Range<TimeInterval>] = []
        for span in spans {
            let start = min(AVAudioFramePosition(span.lowerBound * rate), file.length)
            let count = min(AVAudioFramePosition((span.upperBound - span.lowerBound) * rate), file.length - start)
            guard count > 0, let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(count)) else { throw CocoaError(.fileReadCorruptFile) }
            file.framePosition = start
            try file.read(into: buffer, frameCount: AVAudioFrameCount(count))
            let part = try converter.resampleBuffer(buffer), from = Double(sound.count) / 16_000
            guard !part.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
            sound += part
            places.append(from..<(Double(sound.count) / 16_000))
        }
        let manager = OfflineDiarizerManager(config: OfflineDiarizerConfig())
        manager.initialize(models: try await OfflineDiarizerModels.load(from: SpeechModel.speakers.folder, configuration: setup))
        return try await manager.embedSpans(audioSource: ArrayAudioSampleSource(samples: sound), spans: places)
    }
}
