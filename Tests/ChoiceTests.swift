import Foundation
import Testing
@testable import LocalPlaud

@Suite(.serialized) struct ChoiceTests {
    private static let names = ["speechPlace", "writingPlace", "speechService", "writingService"]

    /// Runs with nothing chosen and puts everything back afterwards.
    private func afterDeleting(_ service: Service, noted: Bool, _ check: () throws -> Void) throws {
        let defaults = UserDefaults.standard, before = Self.names.map { defaults.object(forKey: $0) }
        let note = Keychain.load("choices"), account = Keychain.load("service-\(service.rawValue)")
        defer {
            for (name, value) in zip(Self.names, before) { defaults.set(value, forKey: name) }
            if let note { try? Keychain.save(note, as: "choices") } else { Keychain.remove("choices") }
            if let account { try? Keychain.save(account, as: "service-\(service.rawValue)") } else { Keychain.remove("service-\(service.rawValue)") }
        }
        var new = Account(service)
        new.key = "made-up"; new.address = "http://localhost:1/v1"
        try new.save()
        Work.writing.use(service)
        if !noted { Keychain.remove("choices") }
        for name in Self.names { defaults.removeObject(forKey: name) } // What iOS does when the app is deleted.
        #expect(Work.writing.place == .device)
        Choices.restore()
        try check()
    }

    @Test func remembersWhoWritesAfterReinstalling() throws {
        try afterDeleting(.custom, noted: true) { #expect(Work.writing.place == .api && Work.writing.service == .custom && Work.speech.place == .device) }
    }

    /// An API key alone never decides that notes are sent somewhere.
    @Test func neverPicksAProviderByItself() throws {
        try afterDeleting(.custom, noted: false) { #expect(Work.writing.place == .device || Account.saved(.chatgpt)?.isUsable == true) }
    }

    @MainActor @Test func tellsScreensAtOnce() async {
        let before = UserDefaults.standard.string(forKey: "writingPlace"), note = Keychain.load("choices")
        await confirmation { told in
            withObservationTracking { _ = Work.writing.place } onChange: { told() }
            Work.writing.use(.mac)
            #expect(Work.writing.place == .mac)
        }
        UserDefaults.standard.set(before, forKey: "writingPlace")
        if let note { try? Keychain.save(note, as: "choices") } else { Keychain.remove("choices") }
    }

    @Test func writesWithoutSpacesWhereNobodyDoes() {
        #expect(Transcript.joined(["今日", "は", "いい", "天気", "です。"]) == "今日はいい天気です。")
        #expect(Transcript.joined(["你好", "，", "世界"]) == "你好，世界")
        #expect(Transcript.joined([" Guten", " Tag"]) == "Guten Tag")
        #expect(Transcript.joined(["안녕하세요", "여러분"]) == "안녕하세요 여러분")
        #expect(Transcript.joined(["Das", "東京", "Büro"]) == "Das 東京 Büro")
    }

    @Test func knowsHundredLanguages() {
        #expect(Set(SpokenLanguages.all).count == 100)
        #expect(SpokenLanguages.all.allSatisfy { !SpokenLanguages.name($0).isEmpty && SpokenLanguages.name($0) != $0 }, "\(SpokenLanguages.all.filter { SpokenLanguages.name($0) == $0 })")
        #expect(SpeechModel.whisper.languages.isSuperset(of: ["hi", "tr", "th", "he", "yue"]) && !SpeechModel.ultra.languages.contains("hi"))
        #expect(Whisper(.whisper) != nil && Whisper(.ultra) == nil)
    }

    @Test func skipsSilence() {
        #expect(Whisper.loudest(Array(repeating: 0, count: 16000 * 40)) == nil)
        var sound = [Float](repeating: 0, count: 16000 * 60)
        for index in 16000 * 45..<16000 * 60 { sound[index] = 0.3 }
        #expect(Whisper.loudest(sound).map { $0 >= 16000 * 15 } == true)
    }
}
