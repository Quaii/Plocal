import Foundation

/// Turns timed words into the paragraphs of a transcript.
enum Transcript {
    struct Word: Equatable, Sendable {
        var text: String, start: Double, end: Double
        /// Set when a provider already told the speakers apart.
        var speaker: String?
    }
    struct Turn { var speaker: String, start: Double, end: Double }

    /// A new paragraph starts when the speaker changes, after a long pause, or at the end of a sentence once it is long.
    static func paragraphs(_ words: [Word], turns: [Turn]) -> [Segment] {
        var names: [String: String] = [:]
        func distance(_ turn: Turn, _ time: Double) -> Double { max(turn.start - time, time - turn.end, 0) }
        func speaker(of word: Word) -> String {
            let time = (word.start + word.end) / 2
            let id = word.speaker ?? turns.min { distance($0, time) < distance($1, time) }?.speaker ?? ""
            if let known = names[id] { return known }
            let name = tr("Speaker \(names.count + 1)")
            names[id] = name
            return name
        }
        var out: [Segment] = []
        for word in words {
            let text = word.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let who = speaker(of: word)
            if var last = out.last, last.speaker == who, word.start - last.end < 2,
               !(last.end - last.start > 20 && ".?!。？！।؟۔".contains(last.text.last ?? " ")) {
                last.text += gap(last.text, text) + text
                last.end = word.end
                out[out.count - 1] = last
            } else { out.append(Segment(start: word.start, end: word.end, speaker: who, text: text)) }
        }
        return out
    }

    /// Chinese, Japanese, Thai, Lao, Khmer, Burmese and Tibetan are written without spaces between words.
    private static func gap(_ before: String, _ after: String) -> String {
        func isOpen(_ character: Character?) -> Bool {
            guard let code = character?.unicodeScalars.first?.value else { return false }
            return [0x0E00...0x0FFF, 0x1000...0x109F, 0x1780...0x17FF, 0x3000...0x30FF, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0xFF00...0xFFEF, 0x20000...0x3FFFF].contains { $0.contains(code) }
        }
        return isOpen(before.last) && isOpen(after.first) ? "" : " "
    }

    static func joined(_ words: [String]) -> String {
        words.reduce(into: "") { all, word in
            let word = word.trimmingCharacters(in: .whitespacesAndNewlines)
            if !word.isEmpty { all += (all.isEmpty ? "" : gap(all, word)) + word }
        }
    }

    /// The transcript as text, cut between lines into parts of at most `size` characters.
    static func parts(_ segments: [Segment], size: Int) -> [String] {
        var parts: [String] = [], current = ""
        for segment in segments {
            var line = "\(segment.speaker): \(segment.text)"
            while line.count > size { parts.append(contentsOf: current.isEmpty ? [] : [current]); current = ""; parts.append(String(line.prefix(size))); line = String(line.dropFirst(size)) }
            if !current.isEmpty, current.count + line.count + 1 > size { parts.append(current); current = "" }
            current += (current.isEmpty ? "" : "\n") + line
        }
        return current.isEmpty ? parts : parts + [current]
    }
}
