import AVFoundation
import PDFKit
import SwiftData
import Testing
@testable import LocalPlaud

@MainActor @Suite struct ShareTests {
    private func note(_ lines: Int = 3) -> Recording {
        let talk = (0..<lines).map { Segment(start: Double($0) * 5, end: Double($0) * 5 + 4, speaker: "Anna", text: "Line \($0) about the budget for next year and the garden behind the house.") }
        let made = Recording(key: UUID().uuidString, title: "Budget: Q1/Q2", date: .now, duration: 60, fileName: "none.ogg", source: .recorder, summary: "We talked about money.", points: ["Spend less"], segments: talk)
        return made
    }

    @Test func makesFilesNamedAfterTheNote() throws {
        let shared = SharedNote(note(200))
        let file = try shared.pdf(), paper = try #require(PDFDocument(url: file))
        #expect(file.lastPathComponent == "Budget  Q1 Q2.pdf")
        #expect(paper.pageCount > 2)
        let words = paper.string ?? ""
        for text in ["We talked about money.", "Spend less", "Line 0 about", "Line 199 about"] { #expect(words.contains(text), "\(text)") }
        #expect(try String(contentsOf: shared.write(shared.markdown, as: "md"), encoding: .utf8).hasPrefix("# Budget"))
    }

    @Test func leavesTheTranscriptOutWhenAsked() {
        let short = SharedNote(note(), withTranscript: false)
        #expect(!short.text.contains("Line 1") && !short.markdown.contains("Line 1") && short.transcript.contains("Line 1"))
        #expect(SharedNote(note()).text.contains("Line 1"))
    }

    @Test func turnsTheRecordersFormatIntoOneThatPlaysEverywhere() throws {
        let key = UUID().uuidString, place = AudioFiles.folder.appending(path: "\(key).ogg")
        try Fixtures.ogg.write(to: place)
        defer { try? FileManager.default.removeItem(at: place) }
        let recording = Recording(key: key, title: "Sound", date: .now, duration: 3, fileName: "\(key).ogg", source: .recorder)
        let made = try SharedNote(recording).audio(), sound = try AVAudioFile(forReading: made), old = try AVAudioFile(forReading: place)
        #expect(made.lastPathComponent == "Sound.m4a")
        #expect(abs(Double(sound.length) / sound.processingFormat.sampleRate - Double(old.length) / old.processingFormat.sampleRate) < 0.2)
    }

    @Test func saysSoWhenTheSoundIsGone() throws {
        #expect(throws: SoundMissing.self) { try SharedNote(note()).audio() }
        let empty = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).ogg")
        try Data().write(to: empty)
        #expect(throws: SoundMissing.self) { try AudioFiles.check(empty) }
        #expect(SoundProblem.of(empty) == .missing)
    }

    /// "Couldn't be opened" was said for everything, also for sound that simply wasn't there.
    @Test func tellsMissingSoundFromDamagedSound() throws {
        let place = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).ogg"), player = Player()
        defer { try? FileManager.default.removeItem(at: place) }
        player.load(place)
        #expect(player.problem == .missing)
        try Data("this is not sound".utf8).write(to: place)
        player.load(place)
        #expect(player.problem == .damaged)
        // Copied again, it plays without leaving the page.
        try Fixtures.ogg.write(to: place)
        player.load(place)
        #expect(player.problem == nil)
    }
}
