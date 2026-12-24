import AVFoundation
import Foundation
import Testing
@testable import LocalPlaud

struct HomeTests {
    /// iOS only switches to icons that are in the app, and every accent color needs one.
    @Test func hasAnIconForEveryAccentColor() throws {
        let icons = try #require(Bundle.main.object(forInfoDictionaryKey: "CFBundleIcons") as? [String: Any])
        let others = try #require(icons["CFBundleAlternateIcons"] as? [String: Any])
        #expect(Set(others.keys) == Set(HomeIcon.allCases.compactMap(\.file)))
        for accent in Accent.named { #expect(HomeIcon(matching: accent).rawValue == accent.rawValue) }
        #expect(HomeIcon(matching: .none) == .coral)
        #expect(HomeIcon(matching: Accent(rawValue: "1040F0")) == .blue)
        #expect(HomeIcon(matching: Accent(rawValue: "808080")) == .mono)
    }

    /// Short cards first go beside the tall day card. When their summaries arrive they grow, and must not all stay on the right.
    @Test func dealsCardsOutAgainOnceTheyHaveGrown() {
        let short: [CGFloat] = [400, 90, 90, 90, 90]
        let first = CardColumns.deal(short, columns: 2, spacing: 12, keeping: [])
        #expect(first == [0, 1, 1, 1, 1])
        let grown = CardColumns.deal([400, 330, 330, 330, 330], columns: 2, spacing: 12, keeping: first)
        #expect(grown == [0, 1, 1, 0, 1])
        // Ticking off a task changes a card a little, which must not move the others.
        #expect(CardColumns.deal([370, 330, 330, 330, 330], columns: 2, spacing: 12, keeping: grown) == grown)
    }

    @Test @MainActor func groupsNotesByMonth() throws {
        let start = try #require(Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 20)))
        let notes = (0..<30).map { Recording(key: "\($0)", title: "", date: start.addingTimeInterval(Double($0) * -86_400), duration: 1, fileName: "", source: .recorder) }
        let groups = NoteGroup.months(notes)
        #expect(groups.map(\.notes.count) == [20, 10])
        #expect(groups.flatMap(\.notes).map(\.key) == notes.map(\.key))
    }

    /// 1 November 2026 is a Sunday. Its week used to be an empty row with one day in it.
    @Test func fillsWeeksWithTheDaysBeside() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = 2
        let day = try #require(calendar.date(from: DateComponents(year: 2026, month: 11, day: 15)))
        let month = CalendarMonth(containing: day, in: calendar)
        #expect(month.weeks.count == 6 && month.weeks.allSatisfy { $0.count == 7 })
        #expect(month.weeks[0].map { calendar.component(.day, from: $0.id) } == [26, 27, 28, 29, 30, 31, 1])
        #expect(month.weeks[0].map(\.isInMonth) == [false, false, false, false, false, false, true])
        #expect(month.weeks.joined().count(where: \.isInMonth) == 30)
        #expect(month.row(of: day) == 2)
    }

    /// Today is in the middle, and the weeks beside it start where it ends.
    @Test func keepsTodayInTheMiddleOfTheWeek() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = 2
        func day(_ year: Int, _ month: Int, _ day: Int) throws -> Date { try #require(calendar.date(from: DateComponents(year: year, month: month, day: day))) }
        let today = try day(2026, 12, 23)
        for number in 20...26 { #expect(CalendarWindow.middle(of: try day(2026, 12, number), today: today, in: calendar) == today) }
        #expect(CalendarWindow.middle(of: try day(2026, 12, 19), today: today, in: calendar) == (try day(2026, 12, 16)))
        // The week around 30 December reaches into January.
        let next = try day(2026, 12, 30)
        #expect(CalendarWindow.middle(of: try day(2027, 1, 1), today: today, in: calendar) == next)
        for month in [CalendarMonth(containing: next, in: calendar), CalendarMonth(containing: try day(2027, 1, 1), in: calendar)] {
            let place = month.place(of: next)
            #expect(place.column == 2 && month.days(row: place.row, columns: -1...5).map(\.number) == ["27", "28", "29", "30", "31", "1", "2"])
        }
        // The middle of a week can lie in the week after the last one of the month.
        let january = CalendarMonth(containing: try day(2027, 1, 31), in: calendar)
        let place = january.place(of: try day(2027, 2, 3))
        #expect(place.row == january.weeks.count && january.days(row: place.row, columns: -1...5).first?.number == "31")
    }

    @Test func cropsOnlyInsideThePhoto() {
        var crop = PhotoCrop(photo: CGSize(width: 2_000, height: 1_000), frame: 300)
        #expect(crop.square == CGRect(x: 500, y: 0, width: 1_000, height: 1_000))
        crop.offset = CGSize(width: 9_999, height: 50)
        #expect(crop.settled.square == CGRect(x: 0, y: 0, width: 1_000, height: 1_000))
        crop.zoom = 2; crop.offset = .zero
        #expect(crop.settled.square == CGRect(x: 750, y: 250, width: 500, height: 500))
        crop.zoom = 0.2
        #expect(crop.settled.zoom == 1)
    }

    @Test(arguments: [16_000.0, 44_100, 48_000]) func makesUncompressedImportsSmaller(rate: Double) throws {
        let key = UUID().uuidString, file = AudioFiles.folder.appending(path: "\(key).wav")
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2))
        try autoreleasepool {
            let out = try AVAudioFile(forWriting: file, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 16])
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(rate * 10)))
            buffer.frameLength = buffer.frameCapacity
            for channel in 0..<2 { for index in 0..<Int(buffer.frameLength) { buffer.floatChannelData![channel][index] = sin(Float(index) * 0.05) * 0.3 } }
            try out.write(from: buffer)
        }
        let before = try Data(contentsOf: file).count
        let small = try #require(AudioFiles.compressed(file, key: key))
        defer { try? FileManager.default.removeItem(at: small) }
        #expect(try Data(contentsOf: small).count * 4 < before)
        #expect(!FileManager.default.fileExists(atPath: file.path))
        #expect(AudioFiles.compressed(small, key: key) == nil)
    }
}
