import Foundation

/// One page of the recorder's answer about marked moments:
/// [01][26 00][request u32 @3][total u16 @7][index u16 @9], then 8 bytes for each mark: [unix time u32][type u8][status u8][2 bytes unknown].
struct MarkPage {
    let total: Int
    let times: [UInt32]

    init?(_ packet: Data) {
        let bytes = [UInt8](packet)
        guard bytes.count >= 11 else { return nil }
        total = Int(bytes[7]) | Int(bytes[8]) << 8
        times = stride(from: 11, through: bytes.count - 8, by: 8).map { at in (0..<4).reduce(UInt32(0)) { $0 | UInt32(bytes[at + $1]) << (8 * $1) } }
    }
}

/// The moments marked as important while recording, until they have reached their note.
struct RecorderMarks: Codable, Equatable {
    /// Marks seen while they were made. Only these know the exact place in the sound when a recording was paused.
    struct Live: Codable, Equatable { var start: Date, seconds: [Double] }
    private(set) var live: [Live] = []
    /// What each note has got already, so a mark the user removes doesn't come back.
    private var given: [String: [Double]] = [:]

    private static let key = "recorderMarks"
    static func load() -> RecorderMarks { UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(RecorderMarks.self, from: $0) } ?? RecorderMarks() }
    func save() { UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: Self.key) }

    /// The app and the recorder may disagree a little about when a recording began.
    private func index(_ start: Date) -> Int? { live.firstIndex { abs($0.start.timeIntervalSince(start)) < 15 } }
    func seconds(startedAt start: Date) -> [Double] { index(start).map { live[$0].seconds } ?? [] }

    mutating func add(_ second: Double, startedAt start: Date) {
        if let index = index(start) { live[index].seconds.append(second) } else { live.append(Live(start: start, seconds: [second])) }
        live.removeAll { $0.start < .now.addingTimeInterval(-60 * 86_400) }
    }

    /// The marks of a recording that its note doesn't have yet. `read` are the times the recorder reported, for all its recordings.
    mutating func take(for id: String, startedAt start: Date, duration: Double, read: [Date]) -> [Double] {
        let seen = seconds(startedAt: start)
        let reported = read.map { $0.timeIntervalSince(start) }.filter { $0 >= 0 && $0 <= duration + 2 }.map { min($0, duration) }
        var known = given[id] ?? []
        let new = (seen.count >= reported.count ? seen : reported).sorted().filter { mark in
            // One press can be reported twice.
            guard !known.contains(where: { abs($0 - mark) < 2 }) else { return false }
            known.append(mark)
            return true
        }
        if !new.isEmpty { given[id] = known }
        return new
    }
}
