import Foundation
import Testing
@testable import LocalPlaud

struct SpeakerTrackTests {
    /// A track in which the given voice is heard in each stretch.
    private func track(_ stretches: [(voice: Int, seconds: Double, strength: Float)], others: Float = 0.02) -> SpeakerTrack {
        var track = SpeakerTrack()
        for stretch in stretches {
            for _ in 0..<Int(stretch.seconds * 100) { track.add((0..<8).map { $0 == stretch.voice ? stretch.strength : others }) }
        }
        return track
    }
    private func words(_ text: String, step: Double = 0.4) -> [Transcript.Word] {
        text.split(separator: " ").enumerated().map { .init(text: String($1), start: Double($0) * step, end: Double($0 + 1) * step) }
    }
    private func lines(_ track: SpeakerTrack, _ words: [Transcript.Word], count: Int? = nil) -> [String]? {
        track.assign(words, count: count).map { Transcript.paragraphs($0, turns: []).map { "\($0.speaker.suffix(1)): \($0.text)" } }
    }

    @Test func givesEachWordItsSpeaker() {
        let made = track([(3, 1.2, 0.9), (0, 1.2, 0.9), (3, 1.2, 0.9)])
        #expect(abs(made.seconds - 3.6) < 0.01)
        #expect(lines(made, words("How are you? Very well thanks. Good to hear.")) == ["1: How are you?", "2: Very well thanks.", "1: Good to hear."])
    }

    @Test func movesAChangeToTheEndOfTheSentence() {
        // The second voice is only heard clearly from the word after its first one.
        let made = track([(0, 1.2, 0.9), (0, 0.4, 0.5), (1, 1.2, 0.9)], others: 0.3)
        #expect(lines(made, words("How are you? I am fine thanks.")) == ["1: How are you?", "2: I am fine thanks."])
    }

    @Test func ignoresASlipInsideASentence() {
        let made = track([(0, 1.6, 0.9), (1, 0.4, 0.5), (0, 1.2, 0.9), (1, 2, 0.9)], others: 0.3)
        #expect(lines(made, words("This is one long sentence by one person. Now the other one speaks.")) == ["1: This is one long sentence by one person.", "2: Now the other one speaks."])
    }

    @Test func keepsToTheNumberOfPeople() {
        let made = track([(0, 2, 0.9), (1, 2, 0.9), (2, 1.2, 0.9)])
        let said = words("One two three four five. Six seven eight nine ten. Yes of course.")
        #expect(Set((made.assign(said) ?? []).compactMap(\.speaker)).count == 3)
        #expect(Set((made.assign(said, count: 2) ?? []).compactMap(\.speaker)).count == 2)
        #expect(made.assign(said, count: 5) == nil)
        #expect(SpeakerTrack().assign(said) == nil)
    }
}

struct DiskSpaceTests {
    private let store = NSError(domain: NSCocoaErrorDomain, code: 256, userInfo: [NSFilePathErrorKey: "/x/default.store", "NSSQLiteErrorDomain": 14])

    @Test func tellsAFullDeviceFromOtherTrouble() {
        #expect(DiskSpace.explain(store, free: 5_000_000) == DiskSpace.full)
        #expect(DiskSpace.explain(store, free: 5_000_000_000).map { $0 != DiskSpace.full } == true)
        #expect(DiskSpace.explain(NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC)), free: 5_000_000_000) == DiskSpace.full)
        #expect(DiskSpace.explain(URLError(.timedOut), free: 1) == nil)
    }
}
