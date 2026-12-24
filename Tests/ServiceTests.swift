import AVFoundation
import Foundation
import Testing
@testable import LocalPlaud

struct ServiceTests {
    private typealias Word = Transcript.Word

    @Test func readsEveryProvidersAnswer() throws {
        let eleven = #"{"text":"Guten Tag","words":[{"text":"Guten","start":0.1,"end":0.4,"type":"word","speaker_id":"speaker_0"},{"text":" ","start":0.4,"end":0.5,"type":"spacing"},{"text":"Tag","start":0.5,"end":0.8,"type":"word","speaker_id":"speaker_1"}]}"#
        #expect(try Account.elevenWords(Data(eleven.utf8)) == [Word(text: "Guten", start: 0.1, end: 0.4, speaker: "speaker_0"), Word(text: "Tag", start: 0.5, end: 0.8, speaker: "speaker_1")])
        let deepgram = #"{"results":{"channels":[{"alternatives":[{"transcript":"Hi.","words":[{"word":"hi","punctuated_word":"Hi.","start":1,"end":1.5,"speaker":0}]}]}]}}"#
        #expect(try Account.deepgramWords(Data(deepgram.utf8)) == [Word(text: "Hi.", start: 1, end: 1.5, speaker: "0")])
        let assembly = #"{"status":"completed","words":[{"text":"Hi","start":250,"end":650,"speaker":"A"}]}"#
        #expect(try Account.assemblyWords(Data(assembly.utf8)) == [Word(text: "Hi", start: 0.25, end: 0.65, speaker: "A")])
        let gladia = #"{"status":"done","result":{"transcription":{"utterances":[{"text":"Hallo zusammen.","start":0,"end":2,"speaker":1}]}}}"#
        #expect(try Account.gladiaWords(Data(gladia.utf8)) == [Word(text: "Hallo zusammen.", start: 0, end: 2, speaker: "1")])
        let soniox = #"{"text":"Das Meeting","tokens":[{"text":"Das","start_ms":0,"end_ms":200,"speaker":"1"},{"text":" Mee","start_ms":200,"end_ms":400,"speaker":"1"},{"text":"ting","start_ms":400,"end_ms":600,"speaker":"1"},{"text":" Ja","start_ms":900,"end_ms":1000,"speaker":"2"}]}"#
        #expect(try Account.sonioxWords(Data(soniox.utf8)) == [Word(text: "Das", start: 0, end: 0.2, speaker: "1"), Word(text: " Meeting", start: 0.2, end: 0.6, speaker: "1"), Word(text: " Ja", start: 0.9, end: 1, speaker: "2")])
        // Times count from where the part was cut out.
        #expect(try Account.openWords(Data(#"{"text":"Hi."}"#.utf8), start: 60, duration: 30) == [Word(text: "Hi.", start: 60, end: 90)])
    }

    @Test func keepsTheProvidersSpeakers() {
        let lines = Transcript.paragraphs([Word(text: "Hallo", start: 0, end: 1, speaker: "B"), Word(text: "Hi", start: 1, end: 2, speaker: "A"), Word(text: "Gut", start: 2, end: 3, speaker: "B")],
                                          turns: [Transcript.Turn(speaker: "x", start: 0, end: 3)])
        #expect(lines.map(\.text) == ["Hallo", "Hi", "Gut"])
        #expect(lines[0].speaker == lines[2].speaker && lines[0].speaker != lines[1].speaker)
    }

    @Test func tellsDeepgramAboutTheLanguages() {
        func languages(_ codes: [String]) -> [String] { Account.deepgramQuery("nova-3", codes).filter { $0.name.hasPrefix("language") }.compactMap(\.value) }
        #expect(languages(["de"]) == ["de"])
        #expect(languages([]) == ["multi"])
        #expect(languages(["de", "en"]) == ["multi", "de", "en"])
    }

    @Test func findsTheReasonOfARefusal() {
        #expect(Account.reason(Data(#"{"error":{"message":"Wrong key","type":"x"}}"#.utf8)) == "Wrong key")
        #expect(Account.reason(Data(#"{"detail":{"status":"x","message":"No"}}"#.utf8)) == "No")
        #expect(Account.reason(Data(#"{"err_msg":"Invalid"}"#.utf8)) == "Invalid")
        #expect(Account.reason(Data("Busy".utf8)) == "Busy")
    }

    /// Five seconds of tone, a second of silence, and again.
    @Test func cutsRecordingsWhereItIsQuiet() throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appending(path: "tone.wav"), rate = 48_000.0, seconds = 24.0
        do {
            let format = try #require(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2)), file = try AVAudioFile(forWriting: source, settings: format.settings)
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(rate * seconds)))
            buffer.frameLength = buffer.frameCapacity
            for index in 0..<Int(buffer.frameLength) {
                let time = Double(index) / rate, value = time.truncatingRemainder(dividingBy: 6) < 5 ? Float(sin(time * 2_000)) * 0.5 : 0
                buffer.floatChannelData![0][index] = value; buffer.floatChannelData![1][index] = value
            }
            try file.write(from: buffer)
        }
        let parts = try AudioParts.cut(source, into: folder, shortest: 4, longest: 8)
        #expect(parts.first?.start == 0)
        #expect(abs(parts.map(\.duration).reduce(0, +) - seconds) < 0.1)
        for (part, next) in zip(parts, parts.dropFirst()) {
            #expect(abs(part.start + part.duration - next.start) < 0.001)
            #expect(next.start.truncatingRemainder(dividingBy: 6) > 4.9)
        }
        for part in parts { #expect(abs(Double(try AVAudioFile(forReading: part.file).length) / 16_000 - part.duration) < 0.2) }
    }
}

struct LanguageTests {
    private func text(_ key: String, _ language: String) throws -> String {
        let bundle = try #require(Bundle.main.path(forResource: language, ofType: "lproj").flatMap(Bundle.init(path:)))
        return bundle.localizedString(forKey: key, value: "missing", table: nil)
    }

    @Test func translatesTheApp() throws {
        #expect(try text("Settings", "de") == "Einstellungen")
        #expect(try text("Settings", "en") == "Settings")
        #expect(String(localized: "Speaker \(2)", bundle: AppLanguage.german.bundle) == "Sprecher 2")
        #expect(AppLanguage.german.locale.language.languageCode == .german)
        for template in NoteTemplate.builtIn { for name in [template.name] + template.sections { #expect(try text(name, "de") != "missing", "\(name)") } }
    }

    @Test func partsAreOnlyShownWhenMeasured() {
        #expect(TranscribingStage.preparing.part == nil)
        #expect(TranscribingStage.listening(nil).part == nil)
        #expect(TranscribingStage.listening(0.4).part == 0.4)
    }
}

struct ProgressTests {
    @Test func worksOutTheEndFromTheMeasuredSpeed() throws {
        let now = Date.now
        // Ten percent in ten seconds: at half way, 50 seconds are left.
        let range = try #require(ProgressActivity.estimate([(now.addingTimeInterval(-10), 0.4), (now, 0.5)], now: now))
        #expect(abs(range.upperBound.timeIntervalSince(now) - 50) < 0.01)
        #expect(abs(now.timeIntervalSince(range.lowerBound) - 50) < 0.01)
        #expect(ProgressActivity.estimate([(now, 0.5)], now: now) == nil)
        #expect(ProgressActivity.estimate([(now.addingTimeInterval(-10), 0.5), (now, 0.5)], now: now) == nil)
    }

    @Test func picksOnlyTheFilesAModelNeeds() {
        let needed: Set = ["Encoder.mlmodelc", "vocab.json"]
        #expect(ModelDownloads.isWanted("Encoder.mlmodelc/weights/weight.bin", needed: needed))
        #expect(ModelDownloads.isWanted("config.json", needed: needed))
        for other in ["Encoder.mlmodelcx/a", "EncoderV2.mlmodelc/model.mil", "README.md", "../vocab.json", "Encoder.mlmodelc/../../a", "/vocab.json"] { #expect(!ModelDownloads.isWanted(other, needed: needed), "\(other)") }
    }
}

@MainActor struct NoteLanguageTests {
    private let german = [Segment(start: 0, end: 9, speaker: "A", text: "Wir haben gestern über die Kosten der Server gesprochen und wollen den Vertrag im Januar kündigen.")]
    private let slipped = NoteDraft(title: "Server costs", summary: "They talked about the cost of the servers and want to cancel the contract in January.", points: ["The contract ends in January"], tasks: ["Cancel the contract"], sections: [NoteSection(title: "Decisions", items: ["Cancel it"])])

    @Test func writesInTheChosenOrTheSpokenLanguage() {
        #expect(NoteLanguage.target("German", for: [])?.code == "de")
        #expect(NoteLanguage.target(NoteLanguage.same, for: german)?.name == "German")
        #expect(NoteLanguage.target(NoteLanguage.same, for: []) == nil)
    }

    @Test func translatesANoteThatSlippedIntoEnglish() async {
        let made = NoteDraft(title: "Serverkosten", summary: "Sie haben über die Kosten der Server gesprochen und wollen den Vertrag im Januar kündigen.", points: ["Der Vertrag endet im Januar"], tasks: ["Vertrag kündigen"], sections: [NoteSection(title: "Entscheidungen", items: ["Kündigen"])])
        let note = await NoteWriter.translated(slipped, to: ("German", "de")) { rules, text in
            #expect(rules.contains("into German") && text.contains("Cancel the contract"))
            return made
        }
        #expect(note.summary == made.summary && note.tasks == made.tasks)
        // The template looks its headings up by name.
        #expect(note.sections.map(\.title) == ["Decisions"])
    }

    @Test func leavesARightNoteAndAFailedTranslationAlone() async {
        let kept = await NoteWriter.translated(slipped, to: ("English", "en")) { _, _ in Issue.record("nothing to translate"); return NoteDraft(title: "", summary: "", points: [], tasks: []) }
        #expect(kept == slipped)
        let failed = await NoteWriter.translated(slipped, to: ("German", "de")) { _, _ in throw AppError("no") }
        #expect(failed == slipped)
    }
}
