import CoreML
import FluidAudio
import Foundation

/// How strongly each of up to eight voices is heard at every moment of a recording. Words are matched with this directly,
/// which is more exact than first cutting the recording into turns.
struct SpeakerTrack: Sendable {
    static let voices = 8
    /// The model answers every hundredth of a second. Five answers are put together, so hours of sound need little memory.
    private static let together = 5, step = 0.05
    private var values: [Float] = [], rest: [Float] = []

    var seconds: Double { Double(values.count / Self.voices) * Self.step }

    mutating func add(_ probabilities: [Float]) {
        rest += probabilities
        let size = Self.together * Self.voices, whole = rest.count / size
        for block in 0..<whole {
            for voice in 0..<Self.voices { values.append((0..<Self.together).reduce(Float(0)) { $0 + rest[block * size + $1 * Self.voices + voice] } / Float(Self.together)) }
        }
        rest.removeFirst(whole * size)
    }

    private func heard(from start: Double, to end: Double) -> [Float] {
        let count = values.count / Self.voices
        guard count > 0 else { return Array(repeating: 0, count: Self.voices) }
        let first = min(max(Int(start / Self.step), 0), count - 1), last = min(max(Int((end / Self.step).rounded(.up)), first + 1), count)
        return (0..<Self.voices).map { voice in (first..<last).reduce(Float(0)) { $0 + values[$1 * Self.voices + voice] } / Float(last - first) }
    }

    /// Gives every word its speaker. Nil when fewer voices were heard than there should be.
    func assign(_ words: [Transcript.Word], count: Int? = nil) -> [Transcript.Word]? {
        guard !words.isEmpty, !values.isEmpty else { return nil }
        let heard = words.map { heard(from: $0.start, to: $0.end) }
        func best(_ index: Int, of voices: [Int]) -> Int? { voices.max { heard[index][$0] < heard[index][$1] }.flatMap { heard[index][$0] >= 0.2 ? $0 : nil } }

        // A voice with hardly a word is a noise or a mistake, unless the user says there are that many people.
        var said = Array(repeating: 0, count: Self.voices), time = Array(repeating: 0.0, count: Self.voices)
        for index in words.indices { if let voice = best(index, of: Array(0..<Self.voices)) { said[voice] += 1; time[voice] += words[index].end - words[index].start } }
        var voices = (0..<Self.voices).filter { said[$0] > 0 }.sorted { time[$0] > time[$1] }
        if let count {
            guard voices.count >= count else { return nil }
            voices = Array(voices.prefix(count))
        } else if voices.contains(where: { said[$0] >= 3 || time[$0] >= 1 }) { voices.removeAll { said[$0] < 3 && time[$0] < 1 } }
        guard !voices.isEmpty else { return nil }

        // Words nobody was clearly heard for go to whoever spoke closest to them.
        let sure = words.indices.map { best($0, of: voices) }
        var before: [Int?] = [], after: [Int?] = [], last: Int?
        for index in words.indices { if sure[index] != nil { last = index }; before.append(last) }
        last = nil
        for index in words.indices.reversed() { if sure[index] != nil { last = index }; after.append(last) }
        after.reverse()
        var who = words.indices.map { index -> Int in
            if let voice = sure[index] { return voice }
            switch (before[index], after[index]) {
            case (let left?, let right?): return sure[words[index].start - words[left].end <= words[right].start - words[index].end ? left : right] ?? voices[0]
            case (let one?, nil), (nil, let one?): return sure[one] ?? voices[0]
            default: return voices[0]
            }
        }

        func isClose(_ range: Range<Int>, _ mine: Int, _ other: Int) -> Bool { range.reduce(Float(0)) { $0 + heard[$1][mine] - heard[$1][other] } / Float(range.count) < 0.35 }
        func endsSentence(_ index: Int) -> Bool { words[index].text.trimmingCharacters(in: .whitespaces).last.map { ".?!。？！".contains($0) } ?? false }

        // One or two words in the middle of someone else's sentence are rarely real.
        var start = 0
        while start < who.count {
            var end = start + 1
            while end < who.count, who[end] == who[start] { end += 1 }
            if start > 0, end < who.count, who[start - 1] == who[end], end - start <= 2, words[end - 1].end - words[start].start < 0.7,
               !endsSentence(start - 1), isClose(start..<end, who[start], who[end]) { for index in start..<end { who[index] = who[end] } }
            start = end
        }
        // People mostly take turns between sentences. A change one or two words beside such a place is moved there, if the voices allow it.
        for index in words.indices.dropFirst() where who[index] != who[index - 1] && !endsSentence(index - 1) {
            let left = who[index - 1], right = who[index]
            if let edge = [index - 1, index - 2].first(where: { $0 > 0 && who[$0] == left && endsSentence($0 - 1) }), isClose(edge..<index, left, right) {
                for place in edge..<index { who[place] = right }
            } else if let edge = [index, index + 1].first(where: { $0 < words.count - 1 && who[$0] == right && endsSentence($0) }), isClose(index..<(edge + 1), right, left) {
                for place in index...edge { who[place] = left }
            }
        }
        return words.indices.map { var word = words[$0]; word.speaker = "\(who[$0])"; return word }
    }

    /// Runs entirely on the Neural Engine, and is the most reliable one of this model's versions at counting speakers.
    static let version = Nemotron3Config.preset(named: "c128-split-w8a8") ?? .fast128

    static func load(from folder: URL = SpeechModel.separation.folder, units: MLComputeUnits, progress: ProgressHandler? = nil) async throws -> Nemotron3Models {
        try await Nemotron3Models.loadFromHuggingFace(config: version, cacheDirectory: folder, computeUnits: units, progressHandler: progress)
    }

    static func make(from audio: URL, units: MLComputeUnits, report: @escaping @Sendable (Double) -> Void) async throws -> SpeakerTrack {
        let diarizer = Nemotron3Diarizer(config: version, models: try await load(units: units))
        var source = try AudioParts(audio), track = SpeakerTrack()
        while let (_, sound) = try source.next(shortest: 20, longest: 30) {
            try Task.checkCancellation()
            diarizer.appendAudio(sound)
            for chunk in try diarizer.processBufferedAudio() { track.add(chunk.probabilities) }
            report(source.done)
        }
        for chunk in try diarizer.finishStream() { track.add(chunk.probabilities) }
        return track
    }
}
