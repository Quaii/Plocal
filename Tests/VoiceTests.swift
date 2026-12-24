import Foundation
import Testing
@testable import LocalPlaud

@MainActor struct VoiceTests {
    private func voice(_ name: String, _ values: [Float]) -> Voice { Voice(name: name, prints: [.init(source: "a", values: values)]) }

    @Test func recognisesOnlyClearCases() {
        let anna = voice("Anna", [1, 0, 0]), ben = voice("Ben", [0, 1, 0])
        #expect(Voices.match(["Speaker 1": [0.9, 0.1, 0], "Speaker 2": [0, 0.9, 0.2]], with: [anna, ben]) == ["Speaker 1": anna.id, "Speaker 2": ben.id])
        // A stranger, and somebody who sounds like both.
        #expect(Voices.match(["Speaker 1": [0, 0, 1], "Speaker 2": [1, 1, 0]], with: [anna, ben]).isEmpty)
        // Two speakers are only the same person when both are very alike.
        #expect(Voices.match(["Speaker 1": [1, 0, 0], "Speaker 2": [0.65, 0, 0.76]], with: [anna]) == ["Speaker 1": anna.id])
        #expect(Voices.match(["Speaker 1": [1, 0, 0], "Speaker 2": [0.95, 0, 0.1]], with: [anna]).count == 2)
        #expect(Voices.match(["Speaker 1": [1, 0, 0]], with: []).isEmpty)
    }

    @Test func remembersAndCorrects() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let voices = Voices(file: file)
        voices.learn([1, 0], of: .new("Anna"), from: "note")
        // The same voice in the same note was somebody else after all.
        voices.learn([1, 0], of: .new("Ben"), from: "note")
        #expect(voices.all.map(\.name) == ["Ben"])
        voices.learn([0, 1], of: .me, from: Voices.microphone)
        voices.learn([0.1, 1], of: .me, from: Voices.microphone)
        #expect(voices.me?.prints.count == 1)
        #expect(Voices(file: file).all == voices.all)
    }

    @Test func usesTheClearestStretches() {
        let lines = [Segment(start: 0, end: 1, speaker: "A", text: ""), Segment(start: 10, end: 40, speaker: "A", text: ""), Segment(start: 50, end: 53, speaker: "B", text: "")]
        #expect(VoicePrints.spans(of: "A", in: lines) == [10.2..<20.2])
        #expect(VoicePrints.spans(of: "B", in: lines) == nil)
        #expect(Voices.isUnnamed("Speaker 2") && Voices.isUnnamed("说话人 3") && !Voices.isUnnamed("Anna"))
    }
}
